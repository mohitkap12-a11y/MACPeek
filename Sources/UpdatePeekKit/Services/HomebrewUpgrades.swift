import Foundation
import MacPeekCore
import PrivilegedOpsKit

/// How upgrading one Homebrew package as the signed-in user ended.
public enum BrewUpgradeOutcome: Equatable, Sendable {
    case upgraded
    /// The cask's installer asked for `sudo`, which can't prompt here: it needs the administrator route (`AdminUpdates`).
    case needsPassword
    case failed(message: String)
}

public protocol HomebrewUpgrading: Sendable {
    func upgrade(_ package: OutdatedPackage) async -> BrewUpgradeOutcome
}

/// Runs `brew upgrade <formula>` or `brew upgrade --cask <cask>` as the signed-in user, after the user pressed Update:
/// a fixed executable and argument array (no shell), a name Homebrew itself just listed and that passes the name check,
/// and no auto-update, analytics or hints. Homebrew never needs administrator rights for a formula. A cask whose
/// installer calls `sudo` fails here at once (there is no terminal to ask in) and is reported as `needsPassword`.
public struct BrewUpgrader: HomebrewUpgrading {
    private let runner: CommandRunning
    private let locator: HomebrewLocating

    public init(runner: CommandRunning = ShellCommand(timeout: 1800), locator: HomebrewLocating = StandardHomebrewLocator()) {
        self.runner = runner
        self.locator = locator
    }

    static func arguments(brew: String, package: OutdatedPackage) -> [String] {
        let tail = package.kind == .cask ? ["upgrade", "--cask", package.name] : ["upgrade", package.name]
        return ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1", brew] + tail
    }

    public func upgrade(_ package: OutdatedPackage) async -> BrewUpgradeOutcome {
        guard package.kind != .npm, UpdateActions.isValidPackageName(package.name) else {
            return .failed(message: "MacPeek can't update a package with that name.")
        }
        guard let brew = locator.brewPath() else { return .failed(message: "Homebrew is not installed.") }
        let output: CommandOutput
        do {
            output = try await runner.run("/usr/bin/env", Self.arguments(brew: brew, package: package))
        } catch {
            return .failed(message: "Homebrew could not update \(package.name).")
        }
        if output.status == 0 { return .upgraded }
        let text = (output.stdout + "\n" + output.stderr).lowercased()
        if Self.askedForPassword(text) { return .needsPassword }
        return .failed(message: "Homebrew could not update \(package.name).")
    }

    /// `sudo` with no terminal and no askpass helper: "a terminal is required", "a password is required", "no tty present".
    static func askedForPassword(_ text: String) -> Bool {
        text.contains("sudo:") && (text.contains("terminal is required") || text.contains("password is required")
                                    || text.contains("no tty present") || text.contains("askpass"))
    }
}

/// Which macOS updates MacPeek can install itself, with administrator rights: one update `softwareupdate` listed by
/// label, or every recommended update at once (also when only macOS's own record listed them, without labels).
public enum MacOSInstall {
    public static func task(for update: MacOSUpdate) -> AdminTask? {
        guard let label = update.label else { return nil }
        let task = AdminTask(kind: .macOSUpdate, name: label)
        return AdminValidation.problem(with: task) == nil ? task : nil
    }

    public static let allRecommended = AdminTask(kind: .macOSUpdate, name: AdminTask.allRecommended)

    /// "Install all" is offered when macOS listed at least one update that isn't marked as not recommended.
    public static func offersAllRecommended(_ updates: [MacOSUpdate]) -> Bool {
        updates.contains { $0.isRecommended != false }
    }
}
