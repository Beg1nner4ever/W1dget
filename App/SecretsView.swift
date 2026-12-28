import SwiftUI
import W1dgetKit
import WidgetKit

/// Settings → Secrets: API keys that specs use as `{{secret:NAME}}`. Values go straight to the
/// Keychain and are never shown again, sent to AI clients, or written to specs.
struct SecretsSettingsView: View {
    @Environment(AppModel.self) private var model
    private let store = SecretStore.keychain
    @DeveloperMode private var developer
    @State private var secrets: [SecretInfo] = []
    @State private var selection: String?
    @State private var editing: SecretDraft?
    @State private var deleting: SecretInfo?
    @State private var error: String?

    var body: some View {
        Group {
            if secrets.isEmpty, error == nil {
                EmptyPage(title: "No keys yet", text: "Some services ask for a key before they share data, and a widget will tell you when it needs one. Keys stay in your Mac's Keychain and go only to the website you name. AI apps see a key's name, never the key.") {
                    Button("Add a key…") { editing = SecretDraft() }.buttonStyle(.soft)
                }
            } else {
                list
            }
        }
        .onAppear(perform: reload)
        .confirmationDialog("Delete the key \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { secret in
            Button("Delete", role: .destructive) { delete(secret) }
        } message: { secret in
            let users = model.documents.filter { $0.spec.dataSources.contains { $0.secretNames.contains(secret.name) } }.map(\.spec.name)
            Text(users.isEmpty ? "None of your widgets uses it." : "\(users.formatted(.list(type: .and))) can't update without it.")
        }
        .sheet(item: $editing) { draft in
            SecretEditor(draft: draft) { info, value in
                try store.save(info, value: value)
                reload()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    private var list: some View {
        Form {
            Section {
                ForEach(secrets) { secret in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(developer ? "{{secret:\(secret.name)}}" : secret.name)
                                .textSelection(.enabled)
                            Text(secret.hosts.isEmpty ? "Not sent anywhere yet" : "Only sent to \(secret.hosts.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(secret.hosts.isEmpty ? .red : .secondary)
                        }
                        Spacer()
                        Button("Edit") { editing = SecretDraft(editing: secret) }
                        Button(role: .destructive) { deleting = secret } label: { Image(systemName: "trash") }
                            .help("Delete \(secret.name)")
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                HStack {
                    Text("Keys")
                    Spacer()
                    Button { editing = SecretDraft() } label: { Label("Add", systemImage: "plus") }
                        .buttonStyle(.borderless)
                }
            } footer: {
                Text("Some services ask for a key before they share data. Yours stay in your Mac's Keychain and go only to the website you name here. AI apps see the name of a key, never the key.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
        .formStyle(.grouped)
    }

    private func reload() {
        guard store.isAvailable else { return }
        do {
            secrets = try store.list()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete(_ secret: SecretInfo) {
        do {
            try store.delete(secret.name)
            reload()
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct SecretDraft: Identifiable {
    var id = UUID()
    var name = ""
    var hosts = ""
    /// Set when editing an existing secret: its name can't change and the value is optional.
    var existing: SecretInfo?

    init() {}
    init(editing info: SecretInfo) {
        name = info.name
        hosts = info.hosts.joined(separator: ", ")
        existing = info
    }
}

private struct SecretEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: SecretDraft
    @State private var value = ""
    @State private var error: String?
    let save: (SecretInfo, String?) throws -> Void

    private var hosts: [String] {
        draft.hosts.split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap { SecretInfo.normalizeHost(String($0)) }
    }

    private var invalidHosts: [String] {
        draft.hosts.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
            .filter { SecretInfo.normalizeHost($0) == nil }
    }

    private var canSave: Bool {
        SecretInfo.isValidName(draft.name) && !hosts.isEmpty && invalidHosts.isEmpty
            && (draft.existing != nil || !value.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                TextField("Name", text: $draft.name, prompt: Text("OPENWEATHER_KEY"))
                    .disabled(draft.existing != nil)
                SecureField("Key", text: $value, prompt: Text(draft.existing == nil ? "Paste the API key" : "Unchanged"))
                TextField("Website", text: $draft.hosts, prompt: Text("api.openweathermap.org"))
                if !draft.name.isEmpty && !SecretInfo.isValidName(draft.name) {
                    Text("Use letters, digits and underscores, no spaces.").font(.caption).foregroundStyle(.red)
                }
                if !invalidHosts.isEmpty {
                    Text("Not a website address: \(invalidHosts.joined(separator: ", "))").font(.caption).foregroundStyle(.red)
                }
                Text("The key is only ever sent there, over a secure connection. Separate several with commas; *.example.com also covers its subdomains.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.existing == nil ? "Add" : "Save") {
                    do {
                        try save(SecretInfo(name: draft.name, hosts: hosts), value.isEmpty ? nil : value)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 440)
    }
}
