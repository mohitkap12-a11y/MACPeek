#if os(macOS) && DEBUG
import AppKit
import SwiftUI
import MacPeekCore
import CleanPeekKit

/// Debug builds only: `MacPeek --clean-snapshots <folder>` draws CleanPeek with a sample scan, in light and dark, into
/// PNG files, then quits. Used for the README, the website and design review; it never scans or removes anything.
@MainActor
enum CleanSnapshots {
    static func runIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--clean-snapshots") else { return false }
        let folder = URL(fileURLWithPath: arguments.indices.contains(flag + 1) ? arguments[flag + 1] : "snapshots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        run(into: folder)
        return true
    }

    private static func run(into folder: URL) {
        let suiteName = "app.macpeek.clean-snapshots"
        UserDefaults().removePersistentDomain(forName: suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = AppSettings(defaults: defaults)
        let store = CleanStore()
        let registry = UtilityRegistry(modules: [CleanPeekModule(store: store, settings: settings)], defaults: defaults)
        let router = UtilityRouter(registry: registry)
        store.preview(sample)
        router.go(.utility(UtilityCatalog.cleanPeek.id))
        let popover = {
            AnyView(MainPopoverView().environmentObject(router).environmentObject(registry).environmentObject(settings))
        }
        let size = NSSize(width: 380, height: 640)
        let shots: [(String, CleanReport, Set<CleanCategory>, CleanRun?)] = [
            ("overview", sample, [], nil),
            ("developer", sample, [.developer], nil),
            ("files", sample, [.largeFiles, .duplicates], nil),
            ("apps", sample, [.apps, .containersAndModels], nil),
            ("scanning", CleanReport(scanID: "s0", volume: sample.volume, isScanning: true, phase: "Developer files"), [], nil),
            ("cleaned", sample, [], sampleRun),
            ("blocked", blockedSample, [.developer], nil),
        ]
        for mode in [AppearanceMode.light, .dark] {
            settings.appearance = mode
            for (name, report, expanded, run) in shots {
                store.preview(report, expanded: expanded, run: run)
                // Opened groups are drawn whole, as if scrolled, so the rows show.
                let shotSize = expanded.isEmpty ? size : NSSize(width: size.width, height: 1500)
                let tall = AnyView(VStack(spacing: 0) {
                    PeekHeader(title: UtilityCatalog.cleanPeek.name, subtitle: UtilityCatalog.cleanPeek.tagline, onBack: {})
                    Divider()
                    CleanPeekView().environmentObject(store).environmentObject(settings)
                }
                .frame(width: shotSize.width, height: shotSize.height)
                .environmentObject(router).environmentObject(registry).environmentObject(settings)
                .peekThemed(settings, behindWindow: false))
                SettingsSnapshots.capture(expanded.isEmpty ? popover() : tall, size: shotSize, mode: mode,
                                          to: folder.appendingPathComponent("clean-\(name)-\(mode.rawValue).png"), titled: false, scale: 2)
            }
        }
        UserDefaults().removePersistentDomain(forName: suiteName)
        print("CleanPeek snapshots written to \(folder.path)")
    }

    private static let gb: UInt64 = 1_000_000_000
    private static let mb: UInt64 = 1_000_000
    private static let day: TimeInterval = 86_400

    static var sample: CleanReport {
        let now = Date()
        let items: [CleanItem] = [
            CleanItem(category: .developer, rule: "xcode.derivedData", title: "Xcode build files (DerivedData)",
                      detail: "Intermediate build products. Xcode rebuilds them the next time you build.",
                      path: "~/Library/Developer/Xcode/DerivedData", sizeBytes: 18_400 * mb, safety: .safe, method: .deleteContents, isSelectedByDefault: true),
            CleanItem(category: .developer, rule: "simulator.runtime", title: "iOS 25.4 simulator runtime",
                      detail: "No simulator uses it. Xcode downloads it again if you need it.",
                      path: nil, sizeBytes: 8_900 * mb, safety: .review, method: .simulatorRuntime, target: "8D3A", isSelectedByDefault: false),
            CleanItem(category: .developer, rule: "simulator.device", title: "4 unavailable simulators",
                      detail: "Simulators for runtimes that are no longer installed.", path: nil, sizeBytes: 3_200 * mb,
                      safety: .safe, method: .simulatorDevice, target: "A1B2", isSelectedByDefault: true),
            CleanItem(category: .developer, rule: "project.node_modules", title: "old-landing/node_modules",
                      detail: "Dependencies of a project untouched for 4 months. npm install brings them back.",
                      path: "~/Code/old-landing/node_modules", sizeBytes: 1_100 * mb, lastUsed: now - 120 * day,
                      safety: .safe, method: .delete, isSelectedByDefault: true),
            CleanItem(category: .developer, rule: "cache.npm", title: "npm cache", detail: "Downloaded packages. npm fetches them again when needed.",
                      path: "~/.npm/_cacache", sizeBytes: 2_300 * mb, safety: .safe, method: .deleteContents, isSelectedByDefault: true),
            CleanItem(category: .developer, rule: "cache.homebrew", title: "Homebrew downloads", detail: "Old bottles and source archives.",
                      path: "~/Library/Caches/Homebrew", sizeBytes: 1_700 * mb, safety: .safe, method: .deleteContents, isSelectedByDefault: true),
            CleanItem(category: .cachesAndLogs, rule: "cache.app", title: "Google Chrome cache", detail: "Web pages and images Chrome keeps to load sites faster.",
                      path: "~/Library/Caches/Google", sizeBytes: 1_400 * mb, safety: .safe, method: .deleteContents,
                      isSelectedByDefault: false, note: "Chrome is open. Quit it first, or it rebuilds the cache at once."),
            CleanItem(category: .cachesAndLogs, rule: "cache.app", title: "Spotify cache", detail: "Songs Spotify streamed recently.",
                      path: "~/Library/Caches/com.spotify.client", sizeBytes: 2_100 * mb, safety: .safe, method: .deleteContents, isSelectedByDefault: true),
            CleanItem(category: .cachesAndLogs, rule: "logs", title: "App logs", detail: "Log files apps wrote to ~/Library/Logs.",
                      path: "~/Library/Logs", sizeBytes: 640 * mb, safety: .safe, method: .deleteContents, isSelectedByDefault: true),
            CleanItem(category: .trashAndInstallers, rule: "installer", title: "Xcode_26.xip", detail: "An installer in Downloads, 3 months old.",
                      path: "~/Downloads/Xcode_26.xip", sizeBytes: 11_200 * mb, modified: now - 90 * day, safety: .review, method: .trash, isSelectedByDefault: true),
            CleanItem(category: .apps, rule: "app.unused", title: "Final Cut Pro Trial", detail: "Not opened for 14 months.",
                      path: "/Applications/Final Cut Pro Trial.app", sizeBytes: 5_800 * mb, lastUsed: now - 420 * day,
                      safety: .review, method: .trash),
            CleanItem(category: .apps, rule: "app.leftovers", title: "Zoom leftovers", detail: "Support files of an app that is no longer installed.",
                      path: "~/Library/Application Support/zoom.us", sizeBytes: 480 * mb, safety: .review, method: .trash, isSelectedByDefault: true),
            CleanItem(category: .backups, rule: "ios.backup", title: "iPhone backup", detail: "A local backup from 2025. iCloud may hold a newer one.",
                      path: "~/Library/Application Support/MobileSync/Backup/0000", sizeBytes: 21_000 * mb, modified: now - 300 * day,
                      safety: .review, method: .trash),
            CleanItem(category: .largeFiles, rule: "large", title: "Conference talk.mov", detail: "~/Movies",
                      path: "~/Movies/Conference talk.mov", sizeBytes: 9_400 * mb, lastUsed: now - 240 * day,
                      safety: .personal, method: .trash, note: "Not opened in 8 months."),
            CleanItem(category: .largeFiles, rule: "large", title: "ubuntu-24.04-arm64.iso", detail: "~/VMs",
                      path: "~/VMs/ubuntu-24.04-arm64.iso", sizeBytes: 2_900 * mb, lastUsed: now - 30 * day, safety: .personal, method: .trash),
            CleanItem(category: .duplicates, rule: "duplicate", title: "Holiday 2025.zip", detail: "Same as ~/Documents/Holiday 2025.zip",
                      path: "~/Downloads/Holiday 2025.zip", sizeBytes: 3_600 * mb, safety: .personal, method: .trash),
            CleanItem(category: .containersAndModels, rule: "models.ollama", title: "Ollama models", detail: "5 models. Remove them in ModelPeek.",
                      path: "~/.ollama/models", sizeBytes: 24_000 * mb, safety: .review, method: .openPeek, target: "modelpeek"),
        ]
        return CleanReport(scanID: "sample", items: items,
                           skipped: [CleanSkip(title: "Trash", path: "~/.Trash", reason: .needsFullDiskAccess)],
                           notes: ["Time Machine keeps 2 local snapshots. macOS removes them when it needs the space."],
                           volume: CleanVolume(name: "Macintosh HD", totalBytes: 494 * gb, availableBytes: 9 * gb + 400 * mb,
                                               availableForImportantBytes: 16 * gb),
                           fullDiskAccess: false, startedAt: now - 40, finishedAt: now)
    }

    /// Part of the npm cache belongs to another account, and pip's all of it.
    static var blockedSample: CleanReport {
        var report = sample
        report.items.append(CleanItem(category: .developer, rule: "cache.npm.root", title: "npm cache (partly blocked)",
                                      detail: "Downloaded packages. npm fetches them again when needed.", path: "/Users/you/.npm/_cacache",
                                      sizeBytes: 900 * mb, safety: .safe, method: .deleteContents, isSelectedByDefault: true,
                                      blocked: CleanBlock(bytes: 4_400 * mb, reason: .otherOwner)))
        report.items.append(CleanItem(category: .developer, rule: "cache.pip", title: "pip cache", detail: "Downloaded Python packages.",
                                      path: "/Users/you/Library/Caches/pip", sizeBytes: 700 * mb, safety: .safe, method: .infoOnly,
                                      blocked: CleanBlock(bytes: 700 * mb, reason: .otherOwner)))
        return report
    }

    static var sampleRun: CleanRun {
        let now = Date()
        return CleanRun(startedAt: now - 6, finishedAt: now, requestedBy: "You", results: [
            CleanItemResult(itemID: "a", title: "Xcode build files", category: .developer, sizeBytes: 18_400 * mb, outcome: .deleted),
            CleanItemResult(itemID: "b", title: "Xcode_26.xip", category: .trashAndInstallers, sizeBytes: 11_200 * mb, outcome: .trashed),
        ], availableBefore: 9 * gb, availableAfter: 27 * gb)
    }
}
#endif
