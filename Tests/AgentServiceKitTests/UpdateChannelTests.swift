import XCTest
@testable import AgentServiceKit

final class UpdateChannelTests: XCTestCase {
    func testParsesHiddenChannelCommand() throws {
        XCTAssertEqual(try AgentCommand.parse(["set", "channel", "preview"]), .setChannel(.preview))
        XCTAssertEqual(try AgentCommand.parse(["set", "channel", "beta"]), .setChannel(.preview))
        XCTAssertEqual(try AgentCommand.parse(["set", "Channel", "stable"]), .setChannel(.stable))
        XCTAssertThrowsError(try AgentCommand.parse(["set", "channel", "nightly"]))
        XCTAssertTrue(AgentCommand.setChannel(.preview).needsRoot)
    }

    func testChannelStaysOutOfHelp() {
        XCTAssertFalse(AgentCommand.helpText("set", version: "1.0.0").contains("channel"))
        XCTAssertFalse(AgentCommand.helpText(nil, version: "1.0.0").contains("channel"))
        XCTAssertFalse(AgentConfig().describe(role: nil).contains { $0.0 == "channel" })
        XCTAssertTrue(AgentConfig(channel: .preview).describe(role: nil).contains { $0.0 == "channel" })
    }

    func testConfigDefaultsToStableAndRoundTrips() throws {
        XCTAssertEqual(try JSONDecoder().decode(AgentConfig.self, from: Data("{}".utf8)).channel, .stable)
        XCTAssertEqual(try JSONDecoder().decode(AgentConfig.self, from: Data(#"{"channel":"bogus"}"#.utf8)).channel, .stable)
        let data = try JSONEncoder().encode(AgentConfig(channel: .preview))
        XCTAssertEqual(try JSONDecoder().decode(AgentConfig.self, from: data).channel, .preview)
    }

    func testFeeds() {
        XCTAssertEqual(UpdateChannel.stable.feedURL, "https://macpeekapp.com/agent/latest.json")
        XCTAssertTrue(UpdateChannel.preview.feedURL.hasSuffix("/releases/download/preview-feed/agent-preview.json"))
        XCTAssertEqual(UpdateChannel.version(fromFeed: Data(#"{"tag_name": "v0.4.0-beta.2"}"#.utf8)), "0.4.0-beta.2")
        XCTAssertNil(UpdateChannel.version(fromFeed: Data("nope".utf8)))
    }

    func testTarget() {
        // Preview: betas move forward, a stable release beats its betas.
        XCTAssertEqual(UpdateChannel.target(current: "0.3.9", latest: "0.4.0-beta.1", downgrade: false), "0.4.0-beta.1")
        XCTAssertEqual(UpdateChannel.target(current: "0.4.0-beta.1", latest: "0.4.0-beta.2", downgrade: false), "0.4.0-beta.2")
        XCTAssertEqual(UpdateChannel.target(current: "0.4.0-beta.9", latest: "0.4.0-beta.10", downgrade: false), "0.4.0-beta.10")
        XCTAssertEqual(UpdateChannel.target(current: "0.4.0-beta.2", latest: "0.4.0", downgrade: false), "0.4.0")
        // Never downgrades on its own.
        XCTAssertNil(UpdateChannel.target(current: "0.5.0-beta.1", latest: "0.4.1", downgrade: false))
        XCTAssertNil(UpdateChannel.target(current: "0.4.0", latest: "v0.4.0", downgrade: false))
        // Back to stable: straight to the newest stable, down from a beta.
        XCTAssertEqual(UpdateChannel.target(current: "0.5.0-beta.1", latest: "0.4.1", downgrade: true), "0.4.1")
        XCTAssertNil(UpdateChannel.target(current: "0.4.1", latest: "0.4.1", downgrade: true))
        // Local builds never update.
        XCTAssertNil(UpdateChannel.target(current: "development", latest: "0.4.1", downgrade: true))
    }
}
