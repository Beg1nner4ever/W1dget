import SwiftUI
import W1dgetKit

/// A widget from a file, not yet saved, fetched or drawn with data.
struct WidgetImport: Identifiable {
    let id = UUID()
    let spec: WidgetSpec
}

/// Asks before a widget from someone else becomes active, and says what it will be able to do.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: WidgetImport

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Pocket(width: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add “\(item.spec.name)”?").font(Theme.title).lineLimit(2)
                    if !item.spec.summary.isEmpty { Text(item.spec.summary).foregroundStyle(Theme.secondary).lineLimit(3) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if access.isEmpty, !asks {
                    line("checkmark.circle", "Works by itself. It doesn't go online or read anything on your Mac.", isSensitive: false)
                } else if !access.isEmpty {
                    Text("Starts when you add it").font(Theme.group)
                    ForEach(access, id: \.text) { line($0.symbol, $0.text, isSensitive: $0.isSensitive) }
                }
                if asks {
                    Text("Asks you first").font(Theme.group).padding(.top, 4)
                    line("hand.raised", "Running a command on your Mac. It waits until you have seen and allowed it.", isSensitive: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line) }
            HStack {
                Text("Only add widgets from people you trust.").foregroundStyle(Theme.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.soft).keyboardShortcut(.cancelAction)
                Button("Add widget") { model.add(item.spec, note: "Opened from a file"); dismiss() }.buttonStyle(.soft(.main))
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .interactiveDismissDisabled()
    }

    private func line(_ symbol: String, _ text: String, isSensitive: Bool) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: symbol).foregroundStyle(isSensitive ? Theme.warning : Theme.accent).frame(width: 20)
        }
    }

    private var asks: Bool { item.spec.dataSources.contains { $0.isCommand && !model.isApproved($0.command) } }

    private var access: [(symbol: String, text: String, isSensitive: Bool)] {
        let spec = item.spec, sources = spec.dataSources
        var out: [(String, String, Bool)] = []
        let sites = Self.sites(in: spec)
        // What a script does can't be told from its text, so say what any script could do.
        let scripted = sources.contains(where: \.isScript)
        if !sites.isEmpty {
            out.append(("globe", "Reads from \(sites.prefix(6).formatted(.list(type: .and)))\(sites.count > 6 ? ", and \(sites.count - 6) more" : "").", false))
        } else if !scripted, !spec.hasScript, !spec.imageURLTemplates.isEmpty || sources.contains(where: { !$0.isCommand }) {
            out.append(("globe", "Goes online, without saying where.", true))
        }
        if scripted {
            out.append(("curlybraces", "Runs a script, which can contact any website and send you notifications.", true))
        } else if spec.hasScript {
            // Its pictures can have addresses that are only put together while drawing.
            out.append(("curlybraces", "Is drawn by a script, which can load pictures from any website.", true))
        }
        if sources.contains(where: { $0.isCommand && model.isApproved($0.command) }) { out.append(("hand.raised", "Runs a command you have already allowed.", true)) }
        let keys = Set(sources.flatMap(\.secretNames)).sorted()
        if !keys.isEmpty { out.append(("key", "Uses your key \(keys.formatted(.list(type: .and))). A key only goes to the website you gave it.", true)) }
        return out
    }

    /// The websites a spec names. A script can still contact others.
    static func sites(in spec: WidgetSpec) -> [String] {
        let texts = spec.dataSources.flatMap { [$0.url, $0.script] } + spec.imageURLTemplates + [spec.script]
        let found = texts.flatMap { text in
            // Everything up to the path, so "https://known.com@other.com" shows as other.com.
            text.matches(of: /https?:\/\/([^\/\s"'`?#\\]+)/).compactMap { $0.1.split(separator: "@").last.map { $0.lowercased() } }
        }
        return Set(found).sorted()
    }
}
