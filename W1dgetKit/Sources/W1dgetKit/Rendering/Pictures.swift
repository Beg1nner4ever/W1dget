import AppKit
import Foundation
import SwiftUI

/// A widget as a finished picture, for places that show many at once.
///
/// Running a widget's script and laying it out costs tens of megabytes that a process never quite
/// gives back, so the app orders pictures from a helper that ends when it is done.
public struct PictureOrder: Codable, Sendable {
    public var spec: WidgetSpec
    public var context: DataContext
    public var family: WidgetFamilyKind
    public var dark: Bool
    public var scale: Double
    /// Fetches the data first, over the stand-ins already in `context`. Never runs a command.
    public var fetches: Bool
    /// Only runs the script, for a view that draws the widget itself.
    public var onlyOutput = false

    public init(spec: WidgetSpec, context: DataContext, family: WidgetFamilyKind, dark: Bool, scale: Double, fetches: Bool = false) {
        self.spec = spec
        self.context = context
        self.family = family
        self.dark = dark
        self.scale = scale
        self.fetches = fetches
    }
}

public struct WidgetPicture: Codable, Sendable {
    /// Which order this answers.
    public var index: Int
    public var png: Data?
    /// Something in it didn't load or run.
    public var hasProblem: Bool
    /// The widget as it was drawn, only when a picture can't show it: it has a running timer.
    public var output: ScriptEngine.Output?

    @MainActor
    public static func draw(_ order: PictureOrder, index: Int, resolver: DataResolver = DataResolver()) async -> WidgetPicture {
        var spec = order.spec, context = order.context
        if order.fetches {
            let samples = context.values
            spec.dataSources.removeAll(where: \.isCommand)
            context = await resolver.resolve(spec)
            context.values.merge(samples) { $1 }
            spec = order.spec
        }
        let output = await resolver.render(spec, context: context)
        if order.onlyOutput { return WidgetPicture(index: index, hasProblem: !output.context.errors.isEmpty, output: output) }
        let view = SpecPreview(spec: output.spec, family: order.family, context: output.context)
            .environment(\.colorScheme, order.dark ? .dark : .light)
            .environment(\.isRasterizing, true)
        let renderer = ImageRenderer(content: view)
        renderer.scale = order.scale
        let png = renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        return WidgetPicture(index: index, png: png, hasProblem: !output.context.errors.isEmpty,
                             output: output.spec.ticks(in: order.family) ? output : nil)
    }

    /// The helper's side: reads the orders on standard input and prints each picture on a line of
    /// its own as soon as it is ready.
    @MainActor
    public static func serve() async throws {
        let orders = try JSONDecoder().decode([PictureOrder].self, from: FileHandle.standardInput.readDataToEndOfFile())
        // Those that wait for the network must not hold up the others.
        await withTaskGroup(of: Void.self) { group in
            for (index, order) in orders.enumerated() {
                group.addTask { @MainActor in
                    guard let line = try? JSONEncoder().encode(await draw(order, index: index)) else { return }
                    try? FileHandle.standardOutput.write(contentsOf: line + Data("\n".utf8))
                }
            }
        }
    }

    /// Has the helper draw `orders`. The pictures come in the order they are finished; any that
    /// couldn't be drawn are missing.
    public static func order(_ orders: [PictureOrder], from helper: URL, timeout: TimeInterval = 40) -> AsyncStream<WidgetPicture> {
        AsyncStream { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { continuation.finish() }
                guard let input = try? JSONEncoder().encode(orders) else { return }
                let process = Process(), stdin = Pipe(), stdout = Pipe()
                process.executableURL = helper
                process.arguments = ["pictures"]
                process.standardInput = stdin
                process.standardOutput = stdout
                process.standardError = FileHandle.nullDevice
                // If the helper dies early, writing to it must fail with an error instead of a signal.
                _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                do { try process.run() } catch { return }
                let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                // Write from another thread: both pipes can fill up, and then neither side would move.
                DispatchQueue.global().async {
                    try? stdin.fileHandleForWriting.write(contentsOf: input)
                    try? stdin.fileHandleForWriting.close()
                }
                var buffer = Data()
                while true {
                    let chunk = stdout.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 0x0A) {
                        if let picture = try? JSONDecoder().decode(WidgetPicture.self, from: buffer[buffer.startIndex..<end]) { continuation.yield(picture) }
                        buffer.removeSubrange(buffer.startIndex...end)
                    }
                }
                process.waitUntilExit()
                timer.cancel()
            }
        }
    }
}

extension WidgetSpec {
    /// Whether macOS keeps changing what this size shows between refreshes: a countdown, "in 2 hr".
    func ticks(in family: WidgetFamilyKind) -> Bool {
        layout(for: family)?.nodes.contains { $0.kind == .date && [.timer, .relative, .offset, .time].contains($0.dateStyle) } ?? false
    }
}
