import Foundation

/// Which releases `macpeek-agent update` follows. Preview is a hidden, developer-only opt-in, the agent's counterpart
/// to MacPeek's `receivePreviewBuilds`: `sudo macpeek-agent set channel preview`. It is not listed in `help` or on the
/// website. See docs/release.md, "Preview builds".
public enum UpdateChannel: String, Codable, Sendable, CaseIterable {
    /// Stable releases only: macpeekapp.com/agent/latest.json, rebuilt with the website on each stable release.
    case stable
    /// `vX.Y.Z-beta.N` and stable releases: agent-preview.json on the `preview-feed` pre-release, replaced by every
    /// stable and beta release, like the app's appcast-beta.xml. Served as a release download, not GitHub's rate-limited API.
    case preview

    public static let stableFeed = "https://macpeekapp.com/agent/latest.json"
    public static let previewFeed = "https://github.com/mohitkap12-a11y/MACPeek/releases/download/preview-feed/agent-preview.json"

    public var feedURL: String { self == .preview ? Self.previewFeed : Self.stableFeed }

    /// `preview`/`beta` or `stable`.
    public static func parse(_ value: String) -> UpdateChannel? {
        switch value.lowercased() {
        case "preview", "beta", "previews", "on": return .preview
        case "stable", "release", "off": return .stable
        default: return nil
        }
    }

    /// The version to install, or nil to stay. `current` is this binary's version ("development" in local builds,
    /// which never update). `downgrade`: install `latest` whenever it differs from `current`, so leaving the preview
    /// channel goes straight back to the newest stable release instead of keeping a beta until a newer stable ships.
    public static func target(current: String, latest: String, downgrade: Bool) -> String? {
        guard current != "development", !latest.isEmpty else { return nil }
        let strip = { (v: String) in v.hasPrefix("v") ? String(v.dropFirst()) : v }
        let (c, l) = (strip(current), strip(latest))
        if c == l { return nil }
        if downgrade { return l }
        return VersionOrder.isNewer(l, than: c) ? l : nil
    }

    /// The tag in a feed (`{"tag_name": "vX.Y.Z"}`), without the leading `v`.
    public static func version(fromFeed data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String, !tag.isEmpty else { return nil }
        return tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    }
}
