import Foundation
import SwiftUI

/// Draws widgets to PNG and checks that their content fits.
///
/// The background service must do this in a helper process. Laying out SwiftUI views brings in
/// AppKit, which registers the process with macOS as a running app; the service shares the
/// app's bundle, so from then on opening W1dget would reach the windowless service instead.
/// It also keeps a spec that crashes the renderer from taking the service down.
public struct Drawing: Sendable {
    public struct Request: Codable, Sendable {
        /// With the layouts its script produced, if it has one.
        public var spec: WidgetSpec
        public var context: DataContext
        /// Sizes to draw; empty only checks the layout.
        public var families: [WidgetFamilyKind]
        public var dark: Bool
        /// Draws every size in both looks, smaller, as "<size>-light" and "<size>-dark".
        public var both = false

        public init(spec: WidgetSpec, context: DataContext, families: [WidgetFamilyKind] = [], dark: Bool = false) {
            self.spec = spec
            self.context = context
            self.families = families
            self.dark = dark
        }

        /// The service of an older version may still be running when an update replaces the helper.
        public init(from decoder: Decoder) throws {
            let from = try decoder.container(keyedBy: CodingKeys.self)
            spec = try from.decode(WidgetSpec.self, forKey: .spec)
            context = try from.decode(DataContext.self, forKey: .context)
            families = try from.decode([WidgetFamilyKind].self, forKey: .families)
            dark = try from.decode(Bool.self, forKey: .dark)
            both = try from.decodeIfPresent(Bool.self, forKey: .both) ?? false
        }
    }

    public struct Result: Codable, Sendable {
        /// PNG data by size.
        public var images: [String: Data] = [:]
        /// Content that doesn't fit, in words.
        public var overflows: [String] = []
        /// What would make the design better, in words.
        public var advice: [String] = []
    }

    public struct Failure: LocalizedError {
        public var errorDescription: String?
    }

    public var draw: @Sendable (Request) async throws -> Result

    /// Draws in this process: for the CLI, tests and anything that isn't the service.
    public static let inProcess = Drawing { request in
        await MainActor.run {
            var out = Result()
            for family in request.families {
                @MainActor func image(_ scheme: ColorScheme, scale: CGFloat) -> Data? {
                    PNGRenderer.render(spec: request.spec, family: family, context: request.context, scale: scale, colorScheme: scheme)
                }
                if request.both {
                    out.images[family.rawValue + "-light"] = image(.light, scale: 1.5)
                    out.images[family.rawValue + "-dark"] = image(.dark, scale: 1.5)
                } else {
                    out.images[family.rawValue] = image(request.dark ? .dark : .light, scale: 2)
                }
            }
            out.advice = LayoutCheck.advice(in: request.spec, context: request.context)
            out.overflows = LayoutCheck.overflows(in: request.spec, context: request.context)
            return out
        }
    }

    /// Draws in `executable draw`, the bundled CLI: a request on stdin, a result on stdout.
    public static func helper(_ executable: URL, timeout: TimeInterval = 20) -> Drawing {
        Drawing { request in
            let input = try JSONEncoder().encode(request)
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Swift.Result { try run(executable, input, timeout) })
                }
            }
        }
    }

    private static func run(_ executable: URL, _ input: Data, _ timeout: TimeInterval) throws -> Result {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["draw"]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // If the helper dies early, writing to it must fail with an error instead of a signal.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        // Write from another thread: both pipes can fill up, and then neither side would move.
        DispatchQueue.global().async {
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationStatus == 0, process.terminationReason == .exit,
              let result = try? JSONDecoder().decode(Result.self, from: output) else {
            throw Failure(errorDescription: "Drawing the widget failed. Simplify the layout and try again.")
        }
        return result
    }
}
