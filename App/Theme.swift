import AppKit
import SwiftUI

/// W1dget's look: IBM Plex Mono, acid yellow, warm paper in light mode and near-black in dark.
enum Theme {
    static let bg = dynamic(light: 0xF6F2E6, dark: 0x0A0A0A)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x141414)
    static let raised = dynamic(light: 0xEEE8D4, dark: 0x1B1B1B)
    static let border = dynamic(light: 0xD8CFB4, dark: 0x2A2A2A)
    static let borderStrong = dynamic(light: 0xB8AC8C, dark: 0x4A4A4A)
    static let text = dynamic(light: 0x1A1814, dark: 0xF5F5F0)
    static let muted = dynamic(light: 0x6B6356, dark: 0x949494)
    static let danger = dynamic(light: 0xC13030, dark: 0xFF6B6B)
    static let warning = dynamic(light: 0x9A5B00, dark: 0xFFC857)
    /// Fills only: yellow text is unreadable on paper, so text uses `accentText`.
    static let accent = Color(nsColor: rgb(0xD4FF00))
    static let onAccent = Color(nsColor: rgb(0x0A0A0A))
    static let accentText = dynamic(light: 0x4A6A00, dark: 0xD4FF00)

    static let small: CGFloat = 4
    static let medium: CGFloat = 8

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name = switch weight {
        case .bold: "IBMPlexMono-Bold"
        case .semibold: "IBMPlexMono-SemiBold"
        case .medium: "IBMPlexMono-Medium"
        default: "IBMPlexMono-Regular"
        }
        return .custom(name, size: size)
    }

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The name, with its digit marked: glowing text on black, a highlighter chip on paper.
struct Wordmark: View {
    var size: CGFloat = 18
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            Text("w")
            Text("1")
                .foregroundStyle(scheme == .dark ? Theme.accent : Theme.text)
                .background {
                    if scheme == .light {
                        RoundedRectangle(cornerRadius: size * 0.12).fill(Theme.accent).padding(.vertical, size * 0.2)
                    }
                }
            Text("dget")
        }
        .font(Theme.font(size, .bold))
        .foregroundStyle(Theme.text)
        .accessibilityElement()
        .accessibilityLabel("W1dget")
    }
}

/// `// section`, the small label over a group.
struct Kicker: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text("// \(text)")
            .font(Theme.font(11, .medium))
            .foregroundStyle(Theme.muted)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// `[ label ]`
struct BracketButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, bare, danger }
    var kind: Kind = .normal

    func makeBody(configuration: Configuration) -> some View { Label(kind: kind, configuration: configuration) }

    private struct Label: View {
        let kind: Kind
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            HStack(spacing: 6) {
                Text("[").opacity(0.55).accessibilityHidden(true)
                configuration.label
                Text("]").opacity(0.55).accessibilityHidden(true)
            }
            .font(Theme.font(12, .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(background, in: RoundedRectangle(cornerRadius: Theme.small))
            .overlay {
                if kind != .bare {
                    RoundedRectangle(cornerRadius: Theme.small)
                        .strokeBorder(kind == .primary ? .clear : (hovered ? Theme.borderStrong : Theme.border))
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(Rectangle())
            .onHover { hovered = $0 && isEnabled }
        }

        private var foreground: Color {
            switch kind {
            case .primary: Theme.onAccent
            case .danger: Theme.danger
            case .normal, .bare: hovered ? Theme.accentText : Theme.text
            }
        }

        private var background: Color {
            switch kind {
            case .primary: hovered ? Theme.accent.opacity(0.85) : Theme.accent
            case .normal, .danger: Theme.surface
            case .bare: hovered ? Theme.raised : .clear
            }
        }
    }
}

extension ButtonStyle where Self == BracketButtonStyle {
    static var bracket: BracketButtonStyle { .init() }
    static func bracket(_ kind: BracketButtonStyle.Kind) -> BracketButtonStyle { .init(kind: kind) }
}

/// A row of choices; the selected one is filled.
struct Segments<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(Theme.font(12, selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.bg : Theme.muted)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(selected ? Theme.text : .clear, in: RoundedRectangle(cornerRadius: Theme.small))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.small + 2))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A small state label, such as `needs your ok`.
struct Tag: View {
    let text: String
    var color: Color = Theme.muted
    var body: some View {
        Text(text)
            .font(Theme.font(10, .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: Theme.small).strokeBorder(color.opacity(0.45)))
    }
}

/// A framed block, used for groups in the side panel and dialogs.
struct Panel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.medium))
            .overlay(RoundedRectangle(cornerRadius: Theme.medium).strokeBorder(Theme.border))
    }
}

/// Code or a command with a copy button.
struct CodeBlock: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text)
                .font(Theme.font(11))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                // Never cut off: people decide from this text whether a command may run.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                copyToPasteboard(text)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .foregroundStyle(copied ? Theme.accentText : Theme.muted)
            .help("Copy")
            .accessibilityLabel(copied ? "Copied" : "Copy")
        }
        .padding(10)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.small))
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
