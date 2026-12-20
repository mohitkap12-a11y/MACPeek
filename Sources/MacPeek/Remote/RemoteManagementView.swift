#if os(macOS)
import SwiftUI
import AppKit
import RemoteAgent
import RemoteCrypto
import RemoteProtocol

/// Settings ▸ Remote Management: the off-by-default switch, adding this Mac to a MacPeek Remote account (or the account
/// it belongs to), access from anywhere, and the activity log.
struct RemoteManagementView: View {
    @EnvironmentObject private var remote: RemoteManagementController
    @EnvironmentObject private var intro: RemoteIntroController

    var body: some View {
        Form {
            MacPeekRemoteSection(open: intro.show)
            Section("Connection") {
                Toggle("Allow MacPeek Remote to connect", isOn: Binding(get: { remote.isEnabled }, set: remote.setEnabled))
                Text("When on, devices of the MacPeek Remote account you add this Mac to can reach it as \"\(RemoteManagementController.deviceName)\", over an end-to-end encrypted connection. Nobody else can read anything. When off, nothing listens and nothing is advertised.")
                    .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                if let error = remote.error {
                    Text(error).font(.system(size: 11.5)).foregroundStyle(PeekTheme.warningText)
                }
            }
            if remote.isEnabled, let snapshot = remote.snapshot {
                Section("Permissions") {
                    Toggle("Allow actions", isOn: Binding(get: { remote.allowActions }, set: remote.setAllowActions))
                    Text("Lets your account's devices free ports, quit processes and manage containers, with the same safety checks as on this Mac. Off until you turn it on. Every action is recorded below.")
                        .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                    Toggle("Allow installs", isOn: Binding(get: { remote.allowInstalls }, set: remote.setAllowInstalls))
                        .disabled(!remote.allowActions && !remote.allowInstalls)
                    Text("Lets your account's devices install Homebrew packages, Ollama models and container images on this Mac in batches. Installs run as you. Needs \"Allow actions\". Every install is recorded below.")
                        .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                    AdminInstallsRows()
                    Toggle("Allow runbooks", isOn: Binding(get: { remote.allowRunbooks }, set: remote.setAllowRunbooks))
                        .disabled(!remote.allowActions && !remote.allowRunbooks)
                    Text("Lets your account's devices run saved scripts on this Mac (MacPeek Remote Ultra). They run as you, without a terminal and without administrator rights, each with a time limit. A Mac only runs the exact script it was shown: each run is checked against its fingerprint and recorded below. Needs \"Allow actions\". Turning it off stops a runbook that is running.")
                        .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                    if let running = remote.runningRunbook {
                        HStack {
                            Text("Running “\(running.name)” from \(running.startedBy)").font(.system(size: 11.5))
                            Spacer()
                            Button("Stop") { remote.stopRunbooks() }
                        }
                    }
                }
                if let membership = snapshot.membership {
                    accountSection(membership, snapshot: snapshot)
                    anywhereSection(snapshot)
                    TunnelsSection(snapshot: snapshot)
                } else {
                    joinSection()
                }
                activitySection(snapshot)
                Section("This Mac") {
                    LabeledContent("Key fingerprint") {
                        Text(snapshot.identity.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
        .settingsForm()
    }

    @ViewBuilder
    private func anywhereSection(_ snapshot: AgentState.Snapshot) -> some View {
        Section("Access from anywhere") {
            Toggle("Allow from anywhere", isOn: Binding(get: { remote.allowFromAnywhere }, set: remote.setAllowFromAnywhere))
                .disabled(snapshot.membership == nil && !remote.allowFromAnywhere)
            Text("Lets the devices of this Mac's MacPeek Remote account reach it from any network, through MacPeek's relay, without opening a port. The connection stays end-to-end encrypted: the relay sees only which Mac and which of your devices connect, addresses, times and amounts of data. Actions still need \"Allow actions\".")
                .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            if remote.allowFromAnywhere || snapshot.membership == nil {
                Label(relayText(snapshot), systemImage: relayIcon(snapshot))
                    .font(.caption)
                    .foregroundStyle(remote.relayStatus == .connected ? Color.green : Color.secondary)
            }
        }
    }

    private func relayText(_ snapshot: AgentState.Snapshot) -> String {
        if snapshot.membership == nil {
            return "Available once this Mac is in a MacPeek Remote account: choose Add to my account."
        }
        switch remote.relayStatus {
        case .off: return "Off"
        case .connecting: return "Connecting to the relay…"
        case .connected: return "Reachable from anywhere"
        case .notInAccount: return "The relay does not know this Mac's account yet. It will try again shortly."
        case .waiting(let retryAt, let reason):
            return "\(reason) Trying again \(retryAt.formatted(.relative(presentation: .named)))."
        }
    }

    private func relayIcon(_ snapshot: AgentState.Snapshot) -> String {
        if snapshot.membership == nil { return "person.crop.circle.badge.questionmark" }
        switch remote.relayStatus {
        case .connected: return "globe"
        case .connecting: return "arrow.triangle.2.circlepath"
        default: return "exclamationmark.triangle"
        }
    }

    /// "Add to my account", the only way to add this Mac: its person signs in on the web, MacPeek Remote on their main Mac
    /// approves, and the Mac joins with View and act and Allow from anywhere on.
    @ViewBuilder
    private func joinSection() -> some View {
        Section("MacPeek Remote account") {
            switch remote.joinPhase {
            case .idle:
                Button("Add to my account…") { remote.startJoin() }
                Text("Sign in to your MacPeek Remote account in the browser, then approve this Mac in MacPeek Remote on your main Mac. It is then reachable on this network and from anywhere.")
                    .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            case .starting:
                ProgressView("Asking MacPeek Remote…").controlSize(.small)
            case .signIn(let url):
                Text("Sign in to your MacPeek Remote account in the browser window that opened, then choose Add.").font(.callout)
                HStack {
                    Button("Open the page again") { remote.openJoinPage(url) }
                    Spacer()
                    Button("Cancel", role: .cancel) { remote.cancelJoin() }
                }
            case .waitingForApproval(let account):
                Label("Approve this Mac in MacPeek Remote on your main Mac\(account.isEmpty ? "" : ", signed in as \(account)").",
                      systemImage: "hourglass")
                    .font(.callout)
                Text("This Mac joins as soon as you approve it there.").font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                Button("Cancel", role: .cancel) { remote.cancelJoin() }
            case .joining:
                ProgressView("Joining…").controlSize(.small)
            case .joined(let account):
                Label("Added to \(account)'s account", systemImage: "checkmark.circle").foregroundStyle(.green)
            case .failed(let message):
                Text(message).font(.system(size: 11.5)).foregroundStyle(PeekTheme.warningText)
                Button("Try again") { remote.startJoin() }
            }
        }
    }

    @ViewBuilder
    private func accountSection(_ membership: WorkspaceMembership, snapshot: AgentState.Snapshot) -> some View {
        Section("Account") {
            LabeledContent("Belongs to") { Text("\(membership.name)'s account") }
            Picker("Access", selection: Binding(get: { membership.roleCap }, set: remote.setAccountRole)) {
                ForEach(ConsoleRole.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Text("Every device signed in to this account can connect, with at most this access. Devices removed from the account are refused as soon as one of its consoles tells this Mac.")
                .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            ForEach(membership.devices.sorted { $0.lastConnected > $1.lastConnected }) { device in
                HStack {
                    Circle().fill(snapshot.connectedConsoles.contains(device.id) ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(snapshot.connectedConsoles.contains(device.id) ? "Connected" : "Not connected")
                    Text(device.identity.name).font(.callout)
                    Spacer()
                    Text(device.lastConnected, style: .relative).font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                }
            }
            HStack {
                Spacer()
                Button("Remove from account", role: .destructive) { remote.leaveAccount() }
            }
        }
    }

    @ViewBuilder
    private func activitySection(_ snapshot: AgentState.Snapshot) -> some View {
        Section("Activity") {
            let entries = snapshot.log.entries.suffix(20).reversed()
            if entries.isEmpty {
                Text("Nothing yet.").font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            }
            ForEach(Array(entries)) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.event).font(.caption)
                    Text("\(entry.actor) · \(entry.outcome) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                }
            }
            if !snapshot.log.isIntact {
                Text("The activity log has been changed outside MacPeek.").font(.system(size: 11.5)).foregroundStyle(PeekTheme.warningText)
            }
        }
    }
}
/// What MacPeek Remote is, at the top of Remote management: the console app this switch lets in, what it shows, and
/// the introduction's pictures.
private struct MacPeekRemoteSection: View {
    let open: () -> Void

    var body: some View {
        Section("MacPeek Remote") {
            Text("A separate console app for the Macs you look after, free for up to 3 on your network: each one live, alerts, every Peek and ⌘K search. Pro adds more Macs, 30 days of history, notifications, SSH and port tunnels; Ultra reaches them from anywhere through an end-to-end encrypted relay.")
                .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            Button("See what MacPeek Remote does…", action: open)
                .help("Opens the introduction to MacPeek Remote")
        }
    }
}

/// Settings ▸ Remote Management ▸ Tunnels (MacPeek Remote Pro and Ultra): which ports of this Mac the account's devices may reach through a
/// tunnel, and the tunnels open now, each with Close.
private struct TunnelsSection: View {
    @EnvironmentObject private var remote: RemoteManagementController
    let snapshot: AgentState.Snapshot
    @State private var portsText = ""
    @State private var portsProblem: String?

    var body: some View {
        Section("Tunnels") {
            Picker("Allow tunnels", selection: Binding(get: { remote.tunnels.mode }, set: setMode)) {
                Text("Off").tag(TunnelPolicy.Mode.off)
                Text("SSH only").tag(TunnelPolicy.Mode.ssh)
                Text("SSH and these ports").tag(TunnelPolicy.Mode.sshAndPorts)
                Text("Any port").tag(TunnelPolicy.Mode.anyPort)
            }
            if remote.tunnels.mode == .sshAndPorts {
                TextField("Ports, e.g. 3000, 5432", text: $portsText)
                    .onSubmit(savePorts)
                    .onAppear { portsText = remote.tunnels.ports.map(String.init).joined(separator: ", ") }
                if let portsProblem { Text(portsProblem).font(.system(size: 11.5)).foregroundStyle(PeekTheme.warningText) }
            }
            Text("Lets your account's devices with View and act reach a port on this Mac, such as its SSH server or a dev server, as if it were on theirs: on the local network with MacPeek Remote Pro, or from anywhere with Ultra. Tunnels only reach this Mac itself, never other computers on its network. Each one is shown here and in the menu bar while it is open, and recorded below.")
                .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            if remote.tunnels.allows(TunnelPolicy.sshPort) {
                Text("SSH needs Remote Login on in System Settings ▸ General ▸ Sharing.")
                    .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            }
            ForEach(snapshot.tunnels) { tunnel in
                HStack {
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(.green)
                    VStack(alignment: .leading) {
                        Text("Port \(tunnel.port) · \(tunnel.consoleName)").font(.callout)
                        Text("\(tunnel.viaRelay ? "Through the relay" : "On the local network") · since \(tunnel.openedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                    }
                    Spacer()
                    Button("Close") { remote.closeTunnel(tunnel.id) }
                }
            }
        }
    }

    private func setMode(_ mode: TunnelPolicy.Mode) {
        portsProblem = nil
        let ports = mode == .sshAndPorts ? (TunnelPolicy.parsePorts(portsText) ?? remote.tunnels.ports) : remote.tunnels.ports
        remote.setTunnels(TunnelPolicy(mode: mode, ports: ports))
    }

    private func savePorts() {
        guard let ports = TunnelPolicy.parsePorts(portsText) else {
            portsProblem = "Use port numbers from 1 to 65535, separated by commas."
            return
        }
        portsProblem = nil
        remote.setTunnels(TunnelPolicy(mode: .sshAndPorts, ports: ports))
        portsText = TunnelPolicy(mode: .sshAndPorts, ports: ports).ports.map(String.init).joined(separator: ", ")
    }
}
/// "Allow admin installs": off by default. Why it exists, what it may do, and where macOS asks for approval.
private struct AdminInstallsRows: View {
    @EnvironmentObject private var remote: RemoteManagementController

    var body: some View {
        Toggle("Allow admin installs", isOn: Binding(get: { remote.allowAdminInstalls }, set: remote.setAllowAdminInstalls))
            .disabled(!remote.allowAdminInstalls && !(remote.allowActions && remote.allowInstalls))
        Text("Some installs need administrator rights: macOS updates, Homebrew casks whose installer asks for a password, and global npm packages when Node's folder belongs to the system. Nobody is at the Mac to type that password during a batch, so these fail unless this is on. When on, a small MacPeek helper runs them as administrator, and only them: a fixed list of commands, for MacPeek signed by its developer and run by an administrator of this Mac. Off by default; turning it on needs an administrator's approval in System Settings. Turn it off to remove the helper. Needs \"Allow installs\".")
            .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
        if remote.allowAdminInstalls {
            switch remote.adminHelperStatus {
            case .on:
                Label("Helper approved and running", systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(.green)
            case .needsApproval:
                HStack {
                    Label("Waiting for an administrator to allow \"MacPeek\" in System Settings ▸ General ▸ Login Items", systemImage: "hourglass")
                        .font(.caption).foregroundStyle(PeekTheme.warningText)
                    Spacer()
                    Button("Open Login Items") { AdminInstallsHelper.openApproval() }.controlSize(.small)
                }
            case .unavailable(let message):
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(PeekTheme.warningText)
            case .off:
                EmptyView()
            }
        }
        Color.clear.frame(height: 0)
            .onAppear { remote.refreshAdminHelper() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in remote.refreshAdminHelper() }
            // While macOS waits for approval, look again every few seconds so the row turns green on its own.
            .task(id: remote.adminHelperStatus == .needsApproval) {
                while remote.adminHelperStatus == .needsApproval, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    remote.refreshAdminHelper()
                }
            }
    }
}
#endif
