#if os(macOS)
import SwiftUI
import MacPeekCore
import VitalsKit

/// A row that opens another screen: label, optional value, chevron. Replaces a grey bordered button.
struct SettingsNavRow: View {
    let title: String
    var detail: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if let detail { Text(detail).foregroundStyle(PeekTheme.muted).monospacedDigit() }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Alerts: on by default, each kind with its own switch and threshold.
struct AlertSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings
    /// Opens the recent alerts (in the popover).
    var openAlerts: () -> Void

    private static let gigabyte: UInt64 = 1 << 30

    var body: some View {
        Section("Alerts") {
            Toggle("Alert me when something looks wrong", isOn: $settings.alertsEnabled)
            if settings.alertsEnabled {
                Toggle("A process stays above \(Int(settings.alertSettings.runawayPercent))% CPU", isOn: $settings.alertSettings.runawayEnabled)
                if settings.alertSettings.runawayEnabled {
                    Picker("for", selection: $settings.alertSettings.runawayMinutes) {
                        ForEach([2, 5, 10, 30], id: \.self) { Text("\($0) min").tag($0) }
                    }
                }
                Toggle("A process's memory keeps growing", isOn: $settings.alertSettings.leakEnabled)
                if settings.alertSettings.leakEnabled {
                    Picker("by", selection: $settings.alertSettings.leakGrowthBytes) {
                        ForEach([1, 2, 4, 8].map { UInt64($0) * Self.gigabyte }, id: \.self) {
                            Text("\(ByteCountText.memory($0)) in \(settings.alertSettings.leakMinutes) min").tag($0)
                        }
                    }
                }
                Toggle("Memory pressure is high", isOn: $settings.alertSettings.pressureEnabled)
                Toggle("Swap grows quickly", isOn: $settings.alertSettings.swapEnabled)
                Toggle("Network stays busy", isOn: $settings.alertSettings.networkEnabled)
                if settings.alertSettings.networkEnabled {
                    Picker("above", selection: $settings.alertSettings.networkBytesPerSecond) {
                        ForEach([1_000_000.0, 5_000_000, 20_000_000, 100_000_000], id: \.self) {
                            Text("\(ByteCountText.binary($0))/s for \(settings.alertSettings.networkMinutes) min").tag($0)
                        }
                    }
                }
                Toggle("The Mac is running hot", isOn: $settings.alertSettings.thermalEnabled)
                if !settings.alertSettings.ignoredProcesses.isEmpty {
                    LabeledContent("Never alert about") {
                        Text(settings.alertSettings.ignoredProcesses.joined(separator: ", ")).lineLimit(2)
                    }
                    Button("Alert about every app again") { settings.alertSettings.ignoredProcesses = [] }
                }
                SettingsNavRow(title: "Recent alerts", action: openAlerts)
            }
            Text("Alerts appear in Notification Center and under the bell in MacPeek. The same alert is not repeated within an hour. Checking costs a few cheap readings every 5 seconds and a process scan every 10.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
#endif
