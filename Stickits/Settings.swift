import SwiftUI
import ServiceManagement

enum PinPlacement: String, CaseIterable {
    case desktops = "All desktops"
    case current = "Current desktop"
    case fullscreen = "All desktops and full-screen apps"
}
struct Preferences: View {
    @ObservedObject var workspace: Workspace
    var applyWindowSettings: () -> Void
    @AppStorage("pinPlacement") private var placement = PinPlacement.desktops.rawValue
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var connecting: CloudAccount?
    var body: some View {
        Form {
            Section("Desktop") {
                Picker("Collapse notes into", selection: $workspace.collapseToIcon) {
                    Text("Desktop icon").tag(true)
                    Text("Title bar").tag(false)
                }.pickerStyle(.segmented)
                Text("Choose a desktop icon and a completed-task mark in each note’s ••• menu.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Show pinned notes on", selection: $placement) {
                    ForEach(PinPlacement.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                }.onChange(of: placement) { _, _ in applyWindowSettings() }
                Toggle("Open Stickits at login", isOn: Binding(get: { launchAtLogin }, set: { value in
                    do {
                        if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                    } catch { workspace.problem = error.localizedDescription }
                }))
            }
            Section("Task accounts") {
                HStack { Text("Apple Reminders"); Spacer()
                    Button("Choose lists…") {
                        Task { do { try await workspace.apple.enable(); await workspace.refreshLists() } catch { workspace.problem = error.localizedDescription } }
                    }
                }
                ForEach(workspace.accounts) { account in
                    HStack {
                        VStack(alignment: .leading) { Text(account.label); Text(account.service.rawValue).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Menu("Manage") {
                            Button("Reconnect…") { connecting = account }
                            Button("Disconnect") {
                                do { try Vault.remove(account.id); workspace.status = "\(account.label) disconnected. Reconnect to resume sync." }
                                catch { workspace.problem = error.localizedDescription }
                            }
                        }.fixedSize()
                    }
                }
                HStack {
                    Menu(workspace.accountBusy ? "Waiting for sign-in…" : "Connect account") {
                        ForEach([Service.google, .microsoft], id: \.self) { service in
                            Button(service.rawValue) {
                                let key = service == .google ? "GoogleClientID" : "MicrosoftClientID"
                                connecting = CloudAccount(id: UUID().uuidString, service: service, label: service.rawValue,
                                                          clientID: Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "")
                            }
                        }
                    }.disabled(workspace.accountBusy)
                    Spacer()
                    Button("Refresh lists") { Task { await workspace.refreshLists() } }
                }
                Picker("Default list", selection: Binding(get: { workspace.defaultTarget?.id ?? "" }, set: { id in
                    workspace.defaultTarget = workspace.lists.first { $0.id == id }; workspace.persistSettings()
                })) {
                    Text("Keep tasks on this Mac").tag("")
                    ForEach(workspace.lists) { Text($0.name).tag($0.id) }
                    if let old = workspace.defaultTarget, !workspace.lists.contains(where: { $0.id == old.id }) {
                        Text("\(old.name) (unavailable)").tag(old.id)
                    }
                }
                Text("New dated tasks use this list. Choose a different list from a note’s menu. Linked tasks stay in their original list.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(workspace.syncing ? "Syncing…" : workspace.status).font(.caption).foregroundStyle(.secondary)
                    Spacer(); Button("Sync now") { Task { await workspace.sync() } }.disabled(workspace.syncing)
                }
            }
        }.formStyle(.grouped).frame(width: 490, height: 480)
        .sheet(item: $connecting) { account in
            ConnectionForm(workspace: workspace, account: account) { connecting = nil }
        }
        .alert("Stickits", isPresented: Binding(get: { workspace.problem != nil }, set: { if !$0 { workspace.problem = nil } })) {
            Button("OK") { workspace.problem = nil }
        } message: { Text(workspace.problem ?? "") }
    }
}
struct ConnectionForm: View {
    let workspace: Workspace
    let account: CloudAccount
    let close: () -> Void
    @State private var label: String
    @State private var client: String
    @State private var desktopKey = ""
    private var bundledKey: String? {
        guard account.service == .google, !account.clientID.isEmpty,
              account.clientID == Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String,
              let key = Bundle.main.object(forInfoDictionaryKey: "GoogleDesktopKey") as? String, !key.isEmpty else { return nil }
        return key
    }
    init(workspace: Workspace, account: CloudAccount, close: @escaping () -> Void) {
        self.workspace = workspace; self.account = account; self.close = close
        _label = State(initialValue: account.label); _client = State(initialValue: account.clientID)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect \(account.service.rawValue)").font(.title3.bold())
            TextField("Account label", text: $label)
            if account.clientID.isEmpty { TextField("Desktop OAuth client ID", text: $client) }
            if account.service == .google && bundledKey == nil { SecureField("Desktop client secret, if required", text: $desktopKey) }
            if account.clientID.isEmpty {
                Text("This build needs a registered desktop client. Setup instructions are in the project README.").font(.caption).foregroundStyle(.secondary)
            }
            HStack { Spacer(); Button("Cancel", action: close); Button("Open sign-in") {
                var value = account; value.clientID = client.trimmingCharacters(in: .whitespacesAndNewlines); value.label = label
                let key = bundledKey ?? desktopKey
                close(); Task { await workspace.connect(value, desktopKey: key) }
            }.keyboardShortcut(.defaultAction).disabled(client.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || label.isEmpty) }
        }.padding(22).frame(width: 395)
    }
}

