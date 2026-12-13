import Foundation

/// A fixed sentence for how a task ended, picked from what the tool printed. The tool's own text is only ever shown as
/// `output`, to the account's own devices.
public enum AdminOutcome {
    public static func success(_ task: AdminTask, output: String) -> String {
        let text = output.lowercased()
        switch task.kind {
        case .macOSUpdate:
            if text.contains("restart") || text.contains("reboot") { return "Installed. The Mac needs a restart to finish." }
            return "Installed."
        case .npmGlobal: return "Installed \(task.name)@latest."
        case .brewCask: return task.upgrade ? "Upgraded." : "Installed."
        }
    }

    public static func failure(_ task: AdminTask, output: String) -> String {
        let text = output.lowercased()
        switch task.kind {
        case .macOSUpdate:
            if text.contains("volume owner") || text.contains("stdinpass") || text.contains("authorization")
                || text.contains("requires a password") {
                return "macOS asks a volume owner's password for this update (Apple silicon). Install it in System Settings ▸ Software Update on that Mac."
            }
            if task.name == AdminTask.allRecommended, text.contains("no updates are available") || text.contains("no new software available") {
                return "Software Update found nothing to install."
            }
            if text.contains("no such update") || text.contains("not found") || text.contains("no updates are available") {
                return "macOS lists no update named “\(task.name)” now. It may already be installed."
            }
            if text.contains("could not") && text.contains("download") || text.contains("network") {
                return "The download from Apple failed. Check this Mac's internet connection."
            }
            return "Software Update could not install “\(task.name)”."
        case .npmGlobal:
            if text.contains("e404") || text.contains("404 not found") { return "The npm registry has no package named \(task.name)." }
            if text.contains("enotfound") || text.contains("etimedout") || text.contains("econnreset") {
                return "The download from the npm registry failed. Check this Mac's internet connection."
            }
            return "npm could not install \(task.name)."
        case .brewCask:
            if text.contains("no cask with this name") || text.contains("no available") || text.contains("no formulae or casks found") {
                return "Homebrew has no cask named \(task.name)."
            }
            if text.contains("not installed") { return "\(task.name) isn't installed, so there is nothing to upgrade." }
            if text.contains("could not resolve host") || text.contains("failed to download") || text.contains("curl:") {
                return "The download failed. Check this Mac's internet connection."
            }
            return "Homebrew could not \(task.upgrade ? "upgrade" : "install") \(task.name)."
        }
    }

    /// The last `lines` non-empty lines of a tool's output, at most `characters` long, or nil when it printed nothing.
    public static func tail(_ text: String, lines: Int = 40, characters: Int = 4_000) -> String? {
        let kept = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !kept.isEmpty else { return nil }
        let joined = kept.suffix(lines).joined(separator: "\n")
        return joined.count > characters ? "…" + String(joined.suffix(characters)) : joined
    }
}

/// For MacPeek.app, where the person is at the Mac: one `do shell script … with administrator privileges` per task, so
/// macOS shows its own password dialog and MacPeek never sees the password. The script is built from the same plan the
/// agent's helper runs, every argument quoted.
public enum AdminScript {
    /// `'it'\''s'`: safe for any string in a POSIX shell.
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func line(_ step: AdminStep) -> String {
        let environment = step.environment.sorted { $0.key < $1.key }.map { quote("\($0.key)=\($0.value)") }
        return (["/usr/bin/env", "-i"] + environment + [quote(step.executable)] + step.arguments.map(quote)).joined(separator: " ")
    }

    /// The shell script for a plan: opens the sudo window if the plan needs it (checked with `visudo` first), runs the
    /// steps, and always closes the window and runs the cleanup, even when a step fails.
    public static func shellScript(_ plan: AdminPlan) -> String {
        var lines: [String] = ["set -u"]
        var exitTrap: [String] = plan.cleanup.map { line($0) + " >/dev/null 2>&1" }
        if let user = plan.sudoWindowUser, let contents = SudoWindow.contents(user: user) {
            let file = quote(SudoWindow.path)
            let temporary = quote(SudoWindow.path + ".new")
            exitTrap.insert("/bin/rm -f \(file) \(temporary)", at: 0)
            lines.append("trap \(quote(exitTrap.joined(separator: "; "))) EXIT")
            lines.append("umask 077")
            lines.append("/usr/bin/printf '%s' \(quote(contents)) > \(temporary) || exit 1")
            lines.append("/bin/chmod 0440 \(temporary) && /usr/sbin/visudo -cqf \(temporary) && /bin/mv -f \(temporary) \(file) || exit 1")
        } else if !exitTrap.isEmpty {
            lines.append("trap \(quote(exitTrap.joined(separator: "; "))) EXIT")
        }
        lines += plan.steps.map { line($0) + " 2>&1 || exit $?" }
        return lines.joined(separator: "\n")
    }

    /// An AppleScript string literal.
    static func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `do shell script "…" with prompt "…" with administrator privileges`, for `osascript -e`.
    public static func appleScript(_ plan: AdminPlan, prompt: String) -> String {
        "do shell script \(appleScriptString(shellScript(plan))) with prompt \(appleScriptString(prompt)) with administrator privileges"
    }
}
