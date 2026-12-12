// Set by scripts/build-agent.sh from the release tag; "development" in local builds.
enum AgentBuild {
    static let version = "development"
    /// Apple Developer Team ID whose Developer ID signature `update` requires on a new binary.
    static let teamID = "8FD8P82XPG"
    static let installScript = "https://macpeekapp.com/install.sh"
    static let latestRelease = "https://api.github.com/repos/mohitkap12-a11y/MACPeek/releases/latest"
}
