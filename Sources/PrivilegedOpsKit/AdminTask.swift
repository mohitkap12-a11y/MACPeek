import Foundation

/// One thing that needs administrator rights, from a fixed list. Nothing else ever runs with them: there is no shell, no
/// free-form command and no path from the request, only a kind and a name that `AdminValidation` checks first.
///
/// Used by both apps: `macpeek-agent`'s root helper (MacPeek Remote batches) and MacPeek's UpdatePeek, where the person at
/// the Mac approves each one with macOS's own password dialog.
public struct AdminTask: Equatable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// `softwareupdate --install <label>`, as root. The label is one `softwareupdate --list` printed.
        case macOSUpdate
        /// `npm install --global <name>@latest`, as root, for a Node whose global folder the user cannot write.
        case npmGlobal
        /// `brew install|upgrade --cask <name>`, as the agent's user, with `sudo` allowed for that one command only.
        case brewCask
    }

    public let kind: Kind
    public let name: String

    /// A `macOSUpdate` name meaning every update Software Update recommends (`softwareupdate --install --recommended`).
    /// `*` never appears in a real label.
    public static let allRecommended = "*recommended"
    /// Only for `brewCask`: `brew upgrade` instead of `brew install`.
    public let upgrade: Bool

    public init(kind: Kind, name: String, upgrade: Bool = false) {
        self.kind = kind
        self.name = name
        self.upgrade = upgrade
    }

    private enum CodingKeys: String, CodingKey { case kind, name, upgrade }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        name = try c.decode(String.self, forKey: .name)
        upgrade = try c.decodeIfPresent(Bool.self, forKey: .upgrade) ?? false
    }

    /// "macOS update Safari18.2", "npm package typescript (as administrator)".
    public var title: String {
        switch kind {
        case .macOSUpdate: return name == Self.allRecommended ? "Recommended macOS updates" : "macOS update \(name)"
        case .npmGlobal: return "npm package \(name)"
        case .brewCask: return "Homebrew cask \(name)"
        }
    }
}

/// Checks every name before a command is built. The same rules wherever an `AdminTask` comes from.
public enum AdminValidation {
    /// The reason the task cannot run as written, or nil when it is fine.
    public static func problem(with task: AdminTask) -> String? {
        switch task.kind {
        case .macOSUpdate:
            guard task.name == AdminTask.allRecommended || isMacOSUpdateLabel(task.name) else { return "“\(task.name)” is not a macOS update label." }
            guard !task.upgrade else { return "A macOS update has no upgrade option." }
        case .npmGlobal:
            guard isNpmPackageName(task.name) else { return "“\(task.name)” is not an npm package name." }
            guard !task.upgrade else { return "npm packages always install the latest version." }
        case .brewCask:
            guard isBrewName(task.name) else { return "“\(task.name)” is not a Homebrew cask name." }
        }
        return nil
    }

    /// A `softwareupdate --list` label: "macOS Sequoia 15.2-24C101", "Command Line Tools for Xcode-16.2",
    /// "Safari18.2VenturaAuto-18.2". Letters, digits, spaces and `. - _ ( ) + , :`, never starting with `-`.
    public static func isMacOSUpdateLabel(_ label: String) -> Bool {
        guard !label.isEmpty, label.count <= 200, let first = label.unicodeScalars.first, first != "-", first != " " else { return false }
        return label.unicodeScalars.allSatisfy { s in
            (s.value >= 0x30 && s.value <= 0x39) || (s.value >= 0x41 && s.value <= 0x5A) || (s.value >= 0x61 && s.value <= 0x7A)
                || " .-_()+,:".unicodeScalars.contains(s)
        }
    }

    /// npm names: lowercase letters, digits and `- . _ ~`, optionally scoped (`@scope/name`); a part never starts with
    /// `.`, `_`, `-` or `~`. At most 214 characters, as npm allows.
    public static func isNpmPackageName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 214 else { return false }
        func isValidPart(_ part: Substring) -> Bool {
            guard let first = part.unicodeScalars.first, !".-_~".unicodeScalars.contains(first) else { return false }
            return part.unicodeScalars.allSatisfy { s in
                (s.value >= 97 && s.value <= 122) || (s.value >= 48 && s.value <= 57) || "-._~".unicodeScalars.contains(s)
            }
        }
        if name.hasPrefix("@") {
            let parts = name.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 2 && parts.allSatisfy { isValidPart($0) }
        }
        return isValidPart(Substring(name))
    }

    /// Homebrew names: letters, digits and `@ . _ + - /` (taps: `owner/tap/name`); never starting with `-`, no `..`.
    public static func isBrewName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200, !name.contains(".."), let first = name.unicodeScalars.first else { return false }
        func alnum(_ s: Unicode.Scalar) -> Bool {
            (s.value >= 0x30 && s.value <= 0x39) || (s.value >= 0x41 && s.value <= 0x5A) || (s.value >= 0x61 && s.value <= 0x7A)
        }
        guard alnum(first), name.split(separator: "/", omittingEmptySubsequences: false).count <= 3 else { return false }
        return name.unicodeScalars.allSatisfy { alnum($0) || "@._+-/".unicodeScalars.contains($0) }
    }

    /// A macOS short user name that launchd, `sudo -u` and a sudoers line accept as written.
    public static func isUserName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64, let first = name.unicodeScalars.first, first != "-", first != "." else { return false }
        return name.unicodeScalars.allSatisfy { s in
            (s.value >= 0x30 && s.value <= 0x39) || (s.value >= 0x41 && s.value <= 0x5A) || (s.value >= 0x61 && s.value <= 0x7A)
                || "._-".unicodeScalars.contains(s)
        }
    }
}
