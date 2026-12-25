#if os(macOS)
import SwiftUI
import MacPeekCore
import VitalsKit

// MARK: - General

struct GeneralSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Open MacPeek at login", isOn: Binding(get: { settings.launchAtLogin }, set: settings.setLaunchAtLogin))
                if let error = settings.launchAtLoginError {
                    Text(error).font(.system(size: 11.5)).foregroundStyle(PeekTheme.warningText)
                }
            } header: {
                Text("Startup")
            } footer: {
                SettingsFootnote("MacPeek starts in the menu bar, without a window.")
            }
            Section {
                Picker("Refresh every", selection: $settings.refreshInterval) {
                    ForEach(AppSettings.refreshChoices, id: \.self) { Text(Self.seconds($0)).tag($0) }
                }
            } header: {
                Text("Refreshing")
            } footer: {
                SettingsFootnote("Applies to utilities that refresh live, and to the menu-bar readings. Utilities refresh only while they are on screen.")
            }
            PermissionsSection()
        }
        .settingsForm()
    }

    static func seconds(_ value: Double) -> String { Int(value) == 1 ? "1 second" : "\(Int(value)) seconds" }
}

// MARK: - Utilities

struct UtilitiesSettingsPane: View {
    @EnvironmentObject private var registry: UtilityRegistry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(registry.selection.enabledCount) of \(UtilityCatalog.all.count) utilities on")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(PeekTheme.muted)
                    .padding(.leading, 4)
                UtilityList()
                SettingsFootnote("Utilities that are off do no work at all. Open Details to see what each one reads and the access it needs.")
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
        }
    }
}

// MARK: - Alerts

struct AlertsSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var monitor: VitalsMonitor

    private static let gigabyte: UInt64 = 1 << 30

    var body: some View {
        Form {
            Section {
                Toggle("Alert me when something looks wrong", isOn: $settings.alertsEnabled)
                if !monitor.recentAlerts.isEmpty {
                    SettingsNavRow(title: "Recent alerts", detail: "\(monitor.recentAlerts.count)", symbol: "arrow.up.forward") {
                        router.show(.alerts)
                    }
                }
            } footer: {
                SettingsFootnote("Alerts appear in Notification Center and under the bell in MacPeek. The same alert is not repeated within an hour.")
            }
            if settings.alertsEnabled {
                Section {
                    Toggle("A process stays above \(Int(settings.alertSettings.runawayPercent))% CPU", isOn: $settings.alertSettings.runawayEnabled)
                    if settings.alertSettings.runawayEnabled {
                        Picker("For at least", selection: $settings.alertSettings.runawayMinutes) {
                            ForEach([2, 5, 10, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                        }
                        .padding(.leading, 18)
                    }
                    Toggle("A process's memory keeps growing", isOn: $settings.alertSettings.leakEnabled)
                    if settings.alertSettings.leakEnabled {
                        Picker("Grows by", selection: $settings.alertSettings.leakGrowthBytes) {
                            ForEach([1, 2, 4, 8].map { UInt64($0) * Self.gigabyte }, id: \.self) {
                                Text("\(ByteCountText.memory($0)) in \(settings.alertSettings.leakMinutes) min").tag($0)
                            }
                        }
                        .padding(.leading, 18)
                    }
                } header: {
                    Text("Processes")
                }
                Section {
                    Toggle("Memory pressure is high", isOn: $settings.alertSettings.pressureEnabled)
                    Toggle("Swap grows quickly", isOn: $settings.alertSettings.swapEnabled)
                    Toggle("Network stays busy", isOn: $settings.alertSettings.networkEnabled)
                    if settings.alertSettings.networkEnabled {
                        Picker("Above", selection: $settings.alertSettings.networkBytesPerSecond) {
                            ForEach([1_000_000.0, 5_000_000, 20_000_000, 100_000_000], id: \.self) {
                                Text("\(ByteCountText.binary($0))/s for \(settings.alertSettings.networkMinutes) min").tag($0)
                            }
                        }
                        .padding(.leading, 18)
                    }
                    Toggle("The Mac is running hot", isOn: $settings.alertSettings.thermalEnabled)
                    Toggle("The startup disk is almost full", isOn: $settings.alertSettings.diskEnabled)
                    if settings.alertSettings.diskEnabled {
                        Picker("Less than", selection: $settings.alertSettings.diskFreeBytes) {
                            ForEach([5, 10, 20, 50].map { UInt64($0) * 1_000_000_000 }, id: \.self) {
                                Text("\(ByteCountText.storage(Int64($0))) free").tag($0)
                            }
                        }
                        .padding(.leading, 18)
                    }
                } header: {
                    Text("This Mac")
                } footer: {
                    SettingsFootnote("Checking costs a few cheap readings every 5 seconds and a process scan every 10. The disk alert opens CleanPeek.")
                }
                if !settings.alertSettings.ignoredProcesses.isEmpty {
                    Section {
                        LabeledContent("Never alert about") {
                            Text(settings.alertSettings.ignoredProcesses.joined(separator: ", "))
                                .lineLimit(3)
                                .multilineTextAlignment(.trailing)
                        }
                        Button("Alert about every app again") { settings.alertSettings.ignoredProcesses = [] }
                    } header: {
                        Text("Ignored apps")
                    } footer: {
                        SettingsFootnote("Added with Don't Alert About This App in a notification.")
                    }
                }
            }
        }
        .settingsForm()
    }
}

// MARK: - History

struct HistorySettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var monitor: VitalsMonitor
    @State private var confirmingClear = false
    @State private var confirmingIncidents = false

    var body: some View {
        Form {
            Section {
                Toggle("Keep 24 hours of history", isOn: $settings.historyEnabled)
                if settings.historyEnabled {
                    SettingsNavRow(title: "View history", symbol: "arrow.up.forward") { router.show(.history) }
                }
            } footer: {
                SettingsFootnote("CPU, memory, network, GPU, temperature and power, averaged every 10 seconds and kept on this Mac for a day. Turning it off deletes it.")
            }
            if settings.historyEnabled {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Delete history")
                            Text("MacPeek starts collecting again straight away.")
                                .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                        }
                        Spacer()
                        Button("Delete…", role: .destructive) { confirmingClear = true }
                    }
                }
            }
            incidentsSection
        }
        .settingsForm()
        .task { await monitor.refreshIncidentUsage() }
        .confirmationDialog("Delete every incident on this Mac?", isPresented: $confirmingIncidents, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { Task { await monitor.deleteIncidents() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone. They disappear from MacPeek Remote too. macOS keeps its own crash and panic reports.")
        }
        .confirmationDialog("Delete the last 24 hours of history?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Delete history", role: .destructive) { monitor.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone. MacPeek starts collecting again straight away.")
        }
    }
}

private extension HistorySettingsPane {
    @ViewBuilder var incidentsSection: some View {
        Section {
            Toggle(isOn: $settings.incidentsEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record incidents")
                    Text(monitor.remoteIsOn ? "Notes the busiest apps every 20 seconds. Stays on this Mac until your console asks for it."
                         : "Starts when Remote management is on: incidents are shown in MacPeek Remote.")
                        .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                }
            }
            Toggle(isOn: $settings.incidentReports) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include crash and panic reports")
                    Text("Keeps the app, the time and the reason. The full report is fetched only when you open it.")
                        .font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                }
            }
            .disabled(!settings.incidentsEnabled)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stored on this Mac")
                    Text(incidentUsageText).font(.system(size: 11.5)).foregroundStyle(PeekTheme.muted)
                }
                Spacer()
                Button("Delete All…", role: .destructive) { confirmingIncidents = true }
                    .disabled(monitor.incidentUsage.count == 0)
            }
        } header: {
            Text("Incidents")
        } footer: {
            SettingsFootnote("What was running when memory ran out, the Mac ran hot, an app crashed or the Mac restarted by itself. Recorded: app names with their CPU and memory, and the Mac's temperature and power. Never window titles, file names, web addresses or what you type. MacPeek Remote shows them with Pro and Ultra.")
        }
    }

    var incidentUsageText: String {
        let usage = monitor.incidentUsage
        guard usage.count > 0 else { return "No incidents. They are kept for 30 days." }
        return "\(usage.count) incident\(usage.count == 1 ? "" : "s"), \(ByteCountText.storage(Int64(usage.bytes))). Older than 30 days are removed."
    }
}

// MARK: - Processes

struct ProcessesSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Group app helper processes", isOn: $settings.groupAppHelpers)
            } header: {
                Text("Lists")
            } footer: {
                SettingsFootnote("Browsers and Electron apps run every tab and window in helper processes. Grouping lists them under their app.")
            }
            Section {
                Toggle("Confirm before quitting a process", isOn: $settings.confirmBeforeKill)
                Toggle("Show a notification afterwards", isOn: $settings.showNotifications)
            } header: {
                Text("Quitting processes")
            } footer: {
                SettingsFootnote("MacPeek always asks a process to quit gracefully first. Force quit is a separate, explicit step.")
            }
        }
        .settingsForm()
    }
}

// MARK: - Updates

struct UpdatesSettingsPane: View {
    @EnvironmentObject private var updater: UpdaterService
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Install updates that need your password", isOn: $settings.updatePeekAdminInstalls)
            } header: {
                Text("UpdatePeek")
            } footer: {
                SettingsFootnote("Lets UpdatePeek install macOS updates, and Homebrew and npm updates that need administrator rights. macOS asks for your password each time, in its own dialog; MacPeek never sees it and keeps no rights afterwards. Off: UpdatePeek shows the command to run in Terminal instead.")
            }
            if updater.isAvailable {
                Section {
                    Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                    HStack {
                        Text("Check now")
                        Spacer()
                        Button("Check for Updates…") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                } footer: {
                    SettingsFootnote("About once a day MacPeek asks GitHub whether a newer release exists. Nothing about you or your Mac is sent beyond what any web request includes. Updates are verified with a signature before they are installed.")
                }
                if updater.receivesPreviewBuilds {
                    Section {
                        LabeledContent("Preview builds") {
                            Button("Back to stable") { updater.stopPreviewBuilds() }
                                .help("Stop receiving previews. The installed preview stays until a newer stable release.")
                        }
                    } footer: {
                        SettingsFootnote("This Mac receives preview releases before everyone else.")
                    }
                }
            } else {
                Section {
                    Label("Updates are off in this build", systemImage: "info.circle")
                } footer: {
                    SettingsFootnote("Updates are available in the downloaded release. This build was not packaged with an update key.")
                }
            }
        }
        .settingsForm()
    }
}

// MARK: - Privacy

struct PrivacySettingsPane: View {
    var body: some View {
        Form {
            Section {
                PrivacyRow(symbol: "person.crop.circle.badge.xmark", title: "No account, no telemetry",
                           text: "Everything MacPeek shows is worked out on this Mac. Nothing is sent to MacPeek.")
                PrivacyRow(symbol: "lock.shield", title: "Readings stay on this Mac",
                           text: "Alerts, the menu-bar readings, history and incidents never leave this Mac, except to devices of this Mac's MacPeek Remote account if you turn Remote Management on.")
            }
            Section {
                PrivacyRow(symbol: "arrow.down.circle", title: "Update checks",
                           text: "About once a day, MacPeek asks GitHub for a newer release. You can turn this off in Updates.")
                PrivacyRow(symbol: "hand.tap", title: "Checks you start",
                           text: "NetPeek, DNSPeek and UpdatePeek use the network only when you press a button.")
                PrivacyRow(symbol: "dot.radiowaves.left.and.right", title: "Remote Management, if you turn it on",
                           text: "Talks to MacPeek Remote's service to add this Mac to your account, and lets your account's devices connect on the local network or through the end-to-end encrypted relay.")
            } header: {
                Text("Network use")
            }
        }
        .settingsForm()
    }
}

private struct PrivacyRow: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: symbol, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(PeekTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
#endif
