#if os(macOS)
import SwiftUI
import UpdatePeekKit
import PrivilegedOpsKit
import MacPeekCore

/// UpdatePeek's screen: a summary with Check All, then macOS, Homebrew and npm, each with what its own tool reports and
/// a way to update it. Homebrew and npm update as you; updates that need administrator rights (macOS updates, casks whose
/// installer asks for a password, npm packages in a root-owned folder) use macOS's own password dialog, while Settings ▸
/// Updates allows it.
struct UpdatePeekView: View {
    @EnvironmentObject private var store: UpdateStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SummaryCard()
                MacOSCard(info: store.operatingSystem, state: store.macOS)
                PackageManagerCard(source: .homebrew, state: store.homebrew)
                PackageManagerCard(source: .npm, state: store.npm)
                VStack(alignment: .leading, spacing: 4) {
                    Label("Other apps", systemImage: "questionmark.app").font(.caption.weight(.semibold))
                    Text(UpdateStatusService.otherAppsNotice).font(.caption).foregroundStyle(.secondary)
                }
                .peekCard()
                .accessibilityElement(children: .combine)
                Text(store.allowsAdministrator
                     ? "Updates that need administrator rights ask for your password in macOS's own dialog. MacPeek never sees it and keeps no rights afterwards. Turn this off in Settings ▸ Updates."
                     : "Updates that need administrator rights are off: UpdatePeek shows the command to run in Terminal instead. Turn them on in Settings ▸ Updates.")
                    .font(.caption).foregroundStyle(PeekTheme.muted)
            }
            .padding(12)
        }
        .frame(maxHeight: .infinity)
    }
}

/// How many updates are known, and one button to ask every source.
private struct SummaryCard: View {
    @EnvironmentObject private var store: UpdateStore

    private var isChecking: Bool {
        store.macOS == .checking || store.homebrew == .checking || store.npm == .checking
    }

    private var hasChecked: Bool {
        if case .known = store.macOS { return true }
        if case .checked = store.homebrew { return true }
        if case .checked = store.npm { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if isChecking { ProgressView().controlSize(.small) }
            Button(hasChecked ? "Check Again" : "Check All") { store.checkAll() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isChecking || store.isUpdating)
                .help("Ask Software Update, Homebrew and npm what is out of date (uses the network)")
        }
        .peekCard()
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if isChecking { return "arrow.triangle.2.circlepath" }
        if store.outdatedCount > 0 { return "arrow.down.circle.fill" }
        return hasChecked ? "checkmark.circle.fill" : "questionmark.circle"
    }

    private var tint: Color {
        if store.outdatedCount > 0 { return .orange }
        return hasChecked ? .green : .secondary
    }

    private var title: String {
        if isChecking && !hasChecked { return "Checking for updates…" }
        let count = store.outdatedCount
        if count > 0 { return "\(count) update\(count == 1 ? "" : "s") available" }
        return hasChecked ? "Everything checked is up to date" : "Not checked yet"
    }

    private var subtitle: String {
        hasChecked ? store.operatingSystem.displayString : "Check All asks Software Update, Homebrew and npm."
    }
}

private struct MacOSCard: View {
    @EnvironmentObject private var store: UpdateStore
    @State private var confirming: String?
    let info: OperatingSystemInfo
    let state: MacOSUpdateState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconTile(symbol: "desktopcomputer")
                VStack(alignment: .leading, spacing: 1) {
                    Text("macOS").font(.system(size: 13, weight: .semibold))
                    Text(info.displayString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer(minLength: 4)
                badge
                CopyButton(text: info.displayString, label: "Copy macOS version")
            }
            if let notice = store.macOSNotice { BannerView(banner: notice) }
            statusBody
            if let confirming { confirmation(for: confirming) }
            HStack(spacing: 8) {
                if canInstallAll {
                    Button("Install All Recommended…") { confirming = UpdateStore.allMacOSID }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isUpdating)
                } else {
                    Button("Open Software Update") { SystemSettingsOpener.open(.softwareUpdate) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Open Software Update in System Settings")
                }
                Button("Check") { store.checkMacOS() }
                    .disabled(state == .checking || store.isUpdating)
                    .help("Ask Apple's update servers what is available (uses the network)")
                    .accessibilityLabel("Check for macOS updates")
                if canInstallAll {
                    Button("Software Update") { SystemSettingsOpener.open(.softwareUpdate) }
                        .accessibilityLabel("Open Software Update in System Settings")
                }
                if store.updating == UpdateStore.allMacOSID {
                    ProgressView().controlSize(.small)
                    Text("Installing…").font(.caption).foregroundStyle(.secondary)
                } else if state == .checking {
                    ProgressView().controlSize(.small)
                }
            }
            .controlSize(.small)
        }
        .peekCard()
        .accessibilityElement(children: .contain)
    }

    private var updates: [MacOSUpdate] {
        if case .known(let report) = state { return report.updates }
        return []
    }

    private var canInstallAll: Bool { store.allowsAdministrator && MacOSInstall.offersAllRecommended(updates) }

    @ViewBuilder private var badge: some View {
        switch state {
        case .notChecked: StatusBadge(text: "Not checked", tone: .neutral)
        case .checking: StatusBadge(text: "Checking…", tone: .neutral)
        case .failed: StatusBadge(text: "Check failed", tone: .warning)
        case .known(let report):
            if report.updates.isEmpty {
                StatusBadge(text: "Up to date", tone: .good)
            } else {
                StatusBadge(text: "\(report.updates.count) update\(report.updates.count == 1 ? "" : "s")", tone: .warning)
            }
        }
    }

    @ViewBuilder private var statusBody: some View {
        switch state {
        case .notChecked:
            Text("macOS's own record lists no update. Press Check to ask Apple's update servers.")
                .font(.caption).foregroundStyle(.secondary)
        case .checking:
            Text("Asking Apple's update servers… this can take a minute.").font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        case .known(let report):
            if report.updates.isEmpty {
                Text("macOS reports no new software available.").font(.caption)
            } else {
                ForEach(report.updates) { update in
                    MacOSUpdateRow(update: update, install: { confirming = update.id })
                    Divider().opacity(0.4)
                }
                if !store.allowsAdministrator {
                    Text("Install them in Software Update, or turn on updates that need your password in Settings ▸ Updates.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(sourceNote(report)).font(.caption).foregroundStyle(PeekTheme.muted)
        }
    }

    @ViewBuilder private func confirmation(for id: String) -> some View {
        let update = updates.first { $0.id == id }
        KillConfirmationView(
            title: update.map { "Install \($0.name)? macOS asks for your password." + ($0.requiresRestart == true ? " It needs a restart afterwards." : "") }
                ?? "Install every recommended macOS update? macOS asks for your password. Some need a restart afterwards.",
            confirmLabel: "Install", destructive: false,
            onCancel: { confirming = nil },
            onConfirm: {
                confirming = nil
                store.installMacOS(update)
            })
    }

    private func sourceNote(_ report: MacOSUpdateReport) -> String {
        let when = report.checkedAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
        switch report.source {
        case .macOSRecord:
            return "From macOS's own record of its last check" + (when.map { " (" + $0 + ")" } ?? "") + ". Press Check to ask again."
        case .softwareUpdateTool:
            return "Apple's update servers, asked" + (when.map { " " + $0 } ?? "") + ". On Apple silicon, macOS upgrades themselves install in Software Update."
        }
    }
}

private struct MacOSUpdateRow: View {
    @EnvironmentObject private var store: UpdateStore
    let update: MacOSUpdate
    let install: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(update.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                HStack(spacing: 4) {
                    if let version = update.version { Text("Version \(version)").font(.caption).foregroundStyle(.secondary) }
                    if update.isRecommended == true { StatusBadge(text: "Recommended", tone: .info) }
                    if update.requiresRestart == true { StatusBadge(text: "Restart", tone: .neutral) }
                }
            }
            Spacer(minLength: 4)
            if store.updating == update.id {
                ProgressView().controlSize(.small)
                Text("Installing…").font(.caption).foregroundStyle(.secondary)
            } else if store.allowsAdministrator, MacOSInstall.task(for: update) != nil {
                Button("Install…", action: install)
                    .controlSize(.small)
                    .disabled(store.isUpdating)
                    .accessibilityLabel("Install \(update.name)")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Which package manager a card is about, with its wording. Homebrew answers from its local index; npm asks its registry.
private enum PackageSource {
    case homebrew, npm

    var group: UpdateStore.PackageGroup { self == .homebrew ? .homebrew : .npm }
    var title: String { self == .homebrew ? "Homebrew" : "npm global packages" }
    var symbol: String { self == .homebrew ? "shippingbox" : "cube" }
    var checkLabel: String { self == .homebrew ? "Check Homebrew for outdated packages" : "Check npm for outdated global packages" }
    var notInstalled: String {
        self == .homebrew
            ? "Homebrew isn't installed."
            : "npm wasn't found in /opt/homebrew/bin or /usr/local/bin. npm from nvm, fnm or Volta isn't detected."
    }
    var notChecked: String {
        self == .homebrew
            ? "Press Check to see which formulae and apps Homebrew lists as outdated (brew outdated; Homebrew itself isn't updated)."
            : "Press Check to see which global packages are outdated (npm outdated -g; asks the npm registry)."
    }
    var waiting: String { self == .homebrew ? "Asking Homebrew…" : "Asking npm and its registry…" }
    var none: String { self == .homebrew ? "Everything Homebrew installed is up to date." : "Every global npm package is up to date." }
    func sourceNote(checkedAt: String) -> String {
        switch self {
        case .homebrew:
            return "Checked \(checkedAt), from Homebrew's last-fetched index: run brew update for anything newer."
        case .npm:
            return "Checked \(checkedAt) with the npm registry. Latest can be a new major version: read its notes first."
        }
    }
}

private struct PackageManagerCard: View {
    @EnvironmentObject private var store: UpdateStore
    let source: PackageSource
    let state: PackageCheckState

    private var packages: [OutdatedPackage] { UpdateStore.packages(state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconTile(symbol: source.symbol)
                Text(source.title).font(.system(size: 13, weight: .semibold))
                if !packages.isEmpty { StatusBadge(text: "\(packages.count) outdated", tone: .warning) }
                if case .checked = state, packages.isEmpty { StatusBadge(text: "Up to date", tone: .good) }
                Spacer(minLength: 4)
                if state == .checking { ProgressView().controlSize(.small) }
                if packages.count > 1, canUpdateAll {
                    Button("Update All") { store.updateAll(source.group) }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isUpdating)
                        .accessibilityLabel("Update every outdated \(source == .homebrew ? "Homebrew package" : "npm package")")
                }
                if canCheck {
                    Button("Check") { if source == .homebrew { store.checkHomebrew() } else { store.checkNpm() } }
                        .controlSize(.small)
                        .disabled(store.isUpdating)
                        .accessibilityLabel(source.checkLabel)
                }
            }
            if source == .npm, let notice = store.npmNotice { BannerView(banner: notice) }
            if source == .homebrew, let notice = store.homebrewNotice { BannerView(banner: notice) }
            switch state {
            case .notInstalled:
                Text(source.notInstalled).font(.caption).foregroundStyle(.secondary)
            case .notChecked:
                Text(source.notChecked).font(.caption).foregroundStyle(.secondary)
            case .checking:
                Text(source.waiting).font(.caption).foregroundStyle(.secondary)
            case .failed(let message, let retryable):
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                if retryable { Text("Press Check to try again.").font(.caption).foregroundStyle(.secondary) }
            case .checked(let report):
                if report.packages.isEmpty {
                    Text(source.none).font(.caption)
                }
                ForEach(report.packages) { package in
                    PackageRow(package: package, known: report.packages)
                    Divider().opacity(0.4)
                }
                Text(source.sourceNote(checkedAt: report.checkedAt.formatted(date: .omitted, time: .shortened)))
                    .font(.caption).foregroundStyle(PeekTheme.muted)
            }
        }
        .peekCard()
        .accessibilityElement(children: .contain)
    }

    /// npm's Update All installs each latest version without asking per package, as Homebrew's does.
    private var canUpdateAll: Bool {
        source == .homebrew || packages.allSatisfy { UpdateActions.canUpdateInMacPeek($0, among: packages) }
    }

    private var canCheck: Bool {
        switch state {
        case .notInstalled, .checking: return false
        default: return true
        }
    }
}

private struct PackageRow: View {
    @EnvironmentObject private var store: UpdateStore
    @State private var confirming = false
    @State private var confirmingAdmin = false
    let package: OutdatedPackage
    let known: [OutdatedPackage]

    private var isRunning: Bool { store.updating == package.id }
    private var isWaiting: Bool { store.queued.contains(package.id) }
    private var canUpdate: Bool {
        package.kind == .npm ? UpdateActions.canUpdateInMacPeek(package, among: known) : UpdateActions.isValidPackageName(package.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(package.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        if package.kind != .npm { StatusBadge(text: package.kind == .cask ? "App" : "Formula", tone: .neutral) }
                    }
                    HStack(spacing: 4) {
                        Text(package.installedLabel).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
                        Text(package.currentVersion).fontWeight(.medium)
                    }
                    .font(.caption)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                trailing
                if case .copyUpgradeCommand(let command)? = UpdateActions.action(for: package, among: known) {
                    CopyButton(text: command, label: "Copy the command to update \(package.name)")
                }
            }
            if let result = store.results[package.id], !isRunning {
                Label(result.text, systemImage: result.kind == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(result.kind == .success ? Color.green : Color.orange)
            }
            if let command = store.sudoCommands[package.id] {
                HStack(spacing: 6) {
                    Text(command).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                    Spacer(minLength: 4)
                    if store.allowsAdministrator {
                        Button("Update as Administrator…") { confirmingAdmin = true }
                            .controlSize(.small)
                            .disabled(store.isUpdating)
                    }
                    CopyButton(text: command, label: "Copy the sudo command to update \(package.name)")
                }
            }
            if confirmingAdmin {
                KillConfirmationView(
                    title: "Install \(package.name)@latest as administrator? Its install scripts run with administrator rights: only for packages you trust.",
                    confirmLabel: "Update", destructive: false,
                    onCancel: { confirmingAdmin = false },
                    onConfirm: { confirmingAdmin = false; store.updateAsAdministrator(package) })
            }
            if confirming {
                KillConfirmationView(
                    title: "Install \(package.name)@\(package.currentVersion)? It may be a new major version.",
                    confirmLabel: "Update", destructive: false,
                    onCancel: { confirming = false },
                    onConfirm: { confirming = false; store.update(package) })
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var trailing: some View {
        if isRunning {
            ProgressView().controlSize(.small)
            Text("Updating…").font(.caption).foregroundStyle(.secondary)
        } else if isWaiting {
            Text("Waiting…").font(.caption).foregroundStyle(.secondary)
        } else if canUpdate, store.results[package.id]?.kind != .success {
            Button("Update") {
                // npm's latest can be a new major version, so it asks first; Homebrew updates within what it tracks.
                if package.kind == .npm { confirming = true } else { store.update(package) }
            }
            .controlSize(.small)
            .disabled(store.isUpdating)
            .help(package.kind == .cask ? "If its installer needs your password, macOS asks for it" : "")
            .accessibilityLabel("Update \(package.name)")
        }
    }
}
#endif
