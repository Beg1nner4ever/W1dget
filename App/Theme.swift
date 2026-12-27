import AppKit
import SwiftUI
import W1dgetKit

/// W1dget's look. The widgets bring the color; around them only the composer is loud.
enum Theme {
    static let canvas = dynamic(light: 0xFCFCFC, dark: 0x202223)
    static let sidebar = dynamic(light: 0xEDF0EF, dark: 0x292C2D)
    static let field = dynamic(light: 0xFFFFFF, dark: 0x353839)
    static let line = dynamic(light: 0xD5DAD8, dark: 0x414546)
    /// Around something to type in: strong enough to find.
    static let fieldLine = dynamic(light: 0x87918D, dark: 0x89928F)
    static let text = dynamic(light: 0x1E2423, dark: 0xF4F6F5)
    static let secondary = dynamic(light: 0x59635F, dark: 0xB3BDB9)
    /// Links, main buttons and focus. Dark mode needs the light one to be readable.
    static let accent = dynamic(light: 0x12513F, dark: 0x91E8C1)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x143E32)
    static let selection = dynamic(light: 0xD4E4DD, dark: 0x364D44)
    static let warning = dynamic(light: 0x885009, dark: 0xFFD65A)
    static let danger = dynamic(light: 0xB22939, dark: 0xFF919C)

    static let spruce = Pocket.spruce
    static let butter = Pocket.butter
    static let bubblegum = Pocket.bubblegum
    static let ink = Pocket.ink
    static let onSpruce = Color(nsColor: rgb(0xE4F6EE))
    static let onSpruceQuiet = Color(nsColor: rgb(0xD3EFE3))

    static func composerSwatch(dark: Bool) -> Color { spruce }

    static let title = Font.system(size: 22, weight: .bold)
    static let composer = Font.system(size: 22, weight: .medium)
    static let section = Font.system(size: 16, weight: .semibold)
    static let group = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 13)
    static let small = Font.system(size: 12)

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// A button with a filled or quiet background, sized for a comfortable click.
struct SoftButtonStyle: ButtonStyle {
    enum Kind { case main, quiet, butter }
    var kind: Kind = .quiet

    func makeBody(configuration: Configuration) -> some View { Face(kind: kind, configuration: configuration) }

    private struct Face: View {
        let kind: Kind
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 30)
                .foregroundStyle(foreground)
                .background(background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .brightness(hovered && isEnabled ? (kind == .quiet ? -0.02 : 0.04) : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : kind == .butter ? 0.8 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }

        private var foreground: Color {
            if kind == .butter, !isEnabled { return Theme.onSpruce }
            return switch kind { case .main: Theme.onAccent; case .butter: Theme.ink; case .quiet: Theme.text }
        }

        private var background: Color {
            // Faded yellow on green turns to mud, so the disabled one is a plain wash.
            if kind == .butter, !isEnabled { return Theme.onSpruce.opacity(0.2) }
            return switch kind { case .main: Theme.accent; case .butter: Theme.butter; case .quiet: Theme.text.opacity(0.08) }
        }
    }
}

extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: SoftButtonStyle { SoftButtonStyle() }
    static func soft(_ kind: SoftButtonStyle.Kind) -> SoftButtonStyle { SoftButtonStyle(kind: kind) }
}

/// A plain-text button in the accent color.
struct LinkButtonStyle: ButtonStyle {
    var color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .frame(minHeight: 24)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == LinkButtonStyle {
    static var plainLink: LinkButtonStyle { LinkButtonStyle() }
    static func plainLink(_ color: Color) -> LinkButtonStyle { LinkButtonStyle(color: color) }
}

/// A setting's name with its control at the far end.
struct Row<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        // A long name next to a wide control goes above it instead of being cut off.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(label).lineLimit(1)
                Spacer(minLength: 0)
                control
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(label).fixedSize(horizontal: false, vertical: true)
                control.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(minHeight: 24)
    }
}

/// Exact text such as a command, whole and selectable. Only behind a click or in developer mode.
struct CodeBlock: View {
    let text: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(text)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy") {
                copyToPasteboard(text)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            }
            .buttonStyle(.plainLink)
        }
        .padding(10)
        .background(Theme.text.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
