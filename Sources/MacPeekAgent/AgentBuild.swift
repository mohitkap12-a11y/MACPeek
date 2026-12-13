// Set by scripts/build-agent.sh from the release tag; "development" in local builds.
enum AgentBuild {
    static let version = "development"
    /// Apple Developer Team ID whose Developer ID signature `update` requires on a new binary.
    static let teamID = "8FD8P82XPG"
    static let installScript = "https://macpeekapp.com/install.sh"
    /// The newest version, as `{"tag_name": "vX.Y.Z"}`. Served by macpeekapp.com (Cloudflare), not GitHub's API, whose
    /// 60-an-hour limit per IP a lab of Macs behind one router would hit. The website rebuilds on each stable release.
    static let latestRelease = "https://macpeekapp.com/agent/latest.json"
}
