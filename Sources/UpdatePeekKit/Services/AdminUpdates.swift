import Foundation
import MacPeekCore
import PrivilegedOpsKit

/// Updates that need administrator rights, run from UpdatePeek with the person at the Mac: a Homebrew cask whose
/// installer asks for `sudo`, or an npm package in a global folder the user can't write. Each is one of
/// `PrivilegedOpsKit`'s fixed tasks, the same plan `macpeek-agent`'s root helper runs, handed to macOS's own password
/// dialog (`do shell script … with administrator privileges`). MacPeek never sees the password and keeps no rights after.
public enum AdminUpdates {
    /// The admin task for a package its manager just listed, or nil (formulae never need administrator rights).
    public static func task(for package: OutdatedPackage, among known: [OutdatedPackage]) -> AdminTask? {
        guard known.contains(package) else { return nil }
        let task: AdminTask
        switch package.kind {
        case .formula: return nil
        case .cask: task = AdminTask(kind: .brewCask, name: package.name, upgrade: true)
        case .npm: task = AdminTask(kind: .npmGlobal, name: package.name)
        }
        return AdminValidation.problem(with: task) == nil ? task : nil
    }

    /// What macOS's password dialog says.
    public static func prompt(for task: AdminTask) -> String {
        switch task.kind {
        case .brewCask: return "MacPeek wants to upgrade \(task.name) with Homebrew. Its installer needs administrator rights."
        case .npmGlobal: return "MacPeek wants to install \(task.name)@latest with npm into a folder only an administrator can change."
        case .macOSUpdate:
            if task.name == AdminTask.allRecommended { return "MacPeek wants to install every recommended macOS update." }
            return "MacPeek wants to install the macOS update \(task.name)."
        }
    }

    /// The `osascript -e` argument for a task, or why it can't run. `user` is the person signed in (Homebrew runs as them).
    public static func appleScript(for task: AdminTask, user: String,
                                   tools: AdminTools = AdminTools(brew: AdminTools.brewCandidates.first(where: FileManager.default.isExecutableFile(atPath:)),
                                                                  npm: AdminTools.npmCandidates.first(where: FileManager.default.isExecutableFile(atPath:))))
        -> Result<String, AdminRefusal> {
        AdminPlanner.plan(task, user: user, tools: tools).map { AdminScript.appleScript($0, prompt: prompt(for: task)) }
    }

    /// How `osascript` ended. -128 is the person pressing Cancel in the password dialog.
    public static func result(for task: AdminTask, status: Int32, stdout: String, stderr: String) -> AdminResult {
        if status == 0 { return AdminResult(ok: true, message: AdminOutcome.success(task, output: stdout)) }
        if stderr.contains("(-128)") || stderr.lowercased().contains("user canceled") { return .failed("Cancelled.") }
        let output = stdout + "\n" + stderr
        return .failed(AdminOutcome.failure(task, output: output), output: AdminOutcome.tail(output))
    }

    /// Runs a task with macOS's password dialog. Waits up to four hours (a large cask).
    public static func run(_ task: AdminTask, user: String = NSUserName(), runner: CommandRunning = ShellCommand(timeout: 4 * 3600)) async -> AdminResult {
        let script: String
        switch appleScript(for: task, user: user) {
        case .success(let value): script = value
        case .failure(let refusal): return .failed(refusal.description)
        }
        do {
            let output = try await runner.run("/usr/bin/osascript", ["-e", script])
            return result(for: task, status: output.status, stdout: output.stdout, stderr: output.stderr)
        } catch {
            return .failed("The administrator update did not finish.")
        }
    }
}
