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
                ForEach(access, id: \.text) { line in
                    Label { Text(line.text).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: line.symbol).foregroundStyle(line.isSensitive ? Theme.warning : Theme.accent).frame(width: 20)
                    }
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

    private var access: [(symbol: String, text: String, isSensitive: Bool)] {
        let spec = item.spec, sources = spec.dataSources
        var out: [(String, String, Bool)] = []
        let sites = Self.sites(in: spec)
        // What a script does can't be told from its text, so say what any script could do.
        let scripted = sources.contains(where: \.isScript)
        if !sites.isEmpty {
            out.append(("globe", "Names these websites: \(sites.prefix(6).formatted(.list(type: .and)))\(sites.count > 6 ? ", and \(sites.count - 6) more" : "").", false))
        } else if !scripted, !spec.imageURLTemplates.isEmpty || sources.contains(where: { !$0.isCommand }) {
            out.append(("globe", "Goes online, without saying where.", true))
        }
        if scripted { out.append(("curlybraces", "Contains a script. It can contact any website and send you notifications, starting when you add it.", true)) }
        let commands = Set(sources.filter(\.isCommand).map(\.command))
        let allowed = commands.filter(model.isApproved)
        if commands.count > allowed.count { out.append(("hand.raised", "Wants to run a command on your Mac. The command waits until you have seen and allowed it.", true)) }
        if !allowed.isEmpty { out.append(("hand.raised", "Runs a command you have already allowed, starting when you add it.", true)) }
        let keys = Set(sources.flatMap(\.secretNames)).sorted()
        if !keys.isEmpty { out.append(("key", "Uses your key \(keys.formatted(.list(type: .and))), starting when you add it. A key only goes to the website you gave it.", true)) }
        if out.isEmpty { out.append(("checkmark.circle", "Works by itself. It doesn't go online or read anything on your Mac.", false)) }
        return out
    }

    /// The websites a spec names. A script can still make up others.
    static func sites(in spec: WidgetSpec) -> [String] {
        let texts = spec.dataSources.flatMap { [$0.url, $0.script] } + spec.imageURLTemplates + [spec.script]
        let found = texts.flatMap { text in
            // Everything up to the path, so "https://known.com@other.com" shows as other.com.
            text.matches(of: /https?:\/\/([^\/\s"'`?#\\]+)/).compactMap { $0.1.split(separator: "@").last.map { $0.lowercased() } }
        }
        return Set(found).sorted()
    }
}
