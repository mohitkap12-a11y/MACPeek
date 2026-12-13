import XCTest
@testable import RemoteCrypto

/// A workspace with an owner and one device, built the way MacPeek Remote builds it.
struct TestWorkspace {
    let id = "ws_test"
    let key = WorkspaceKeys.newPrivateKey()
    let memberKey = WorkspaceKeys.newPrivateKey()
    let device = DeviceIdentity(name: "Laptop")

    var publicKey: Data { try! WorkspaceKeys.publicKey(of: key) }

    func member(_ role: WorkspaceRole = .owner, id memberID: String = "m_owner", key signingKey: Data? = nil,
                issuer: Data? = nil) throws -> MemberCertificate {
        try MemberCertificate.issue(workspaceID: id, memberID: memberID,
                                    signingKey: signingKey ?? WorkspaceKeys.publicKey(of: memberKey), role: role,
                                    issuedAt: 1_700_000_000_000, issuerPrivateKey: issuer ?? key)
    }

    func deviceCertificate(for identity: DeviceIdentity? = nil, memberID: String = "m_owner", memberPrivateKey: Data? = nil) throws
        -> DeviceCertificate {
        let identity = identity ?? device
        return try DeviceCertificate.issue(workspaceID: id, memberID: memberID, deviceID: "d_\(identity.name)",
                                           signingKey: identity.publicIdentity.signingKey, name: identity.name,
                                           issuedAt: 1_700_000_000_000, memberPrivateKey: memberPrivateKey ?? memberKey)
    }

    func chain(_ role: WorkspaceRole = .owner, for identity: DeviceIdentity? = nil) throws -> WorkspaceChain {
        WorkspaceChain(members: [try member(role)], device: try deviceCertificate(for: identity))
    }

    func grant(for identity: DeviceIdentity? = nil) throws -> WorkspaceGrant {
        WorkspaceGrant(workspaceID: id, workspaceKey: publicKey, name: "me@example.com", chain: try chain(for: identity))
    }

    func revocations(_ sequence: Int, _ keys: [Data]) throws -> RevocationList {
        try RevocationList.issue(workspaceID: id, sequence: sequence, revokedKeys: keys, workspacePrivateKey: key)
    }
}

final class WorkspaceTests: XCTestCase {
    private func v2(_ workspace: TestWorkspace, kind: DeviceKind = .assistant, cap: WorkspaceRole, scope: MacScope = .all,
                    name: String = "Claude Code") throws -> DeviceCertificate {
        try DeviceCertificate.issueV2(workspaceID: workspace.id, memberID: "m_owner", deviceID: "d_assistant",
                                      signingKey: workspace.device.publicIdentity.signingKey, name: name, kind: kind, accessCap: cap,
                                      macScope: scope, issuedAt: 1_700_000_000_000, memberPrivateKey: workspace.memberKey)
    }

    func testVersion2CapsTheMembersRole() throws {
        let workspace = TestWorkspace()
        let deviceKey = workspace.device.publicIdentity.signingKey
        let readOnly = WorkspaceChain(members: [try workspace.member(.owner)], device: try v2(workspace, cap: .viewer))
        XCTAssertEqual(try readOnly.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey), .viewer)
        let acts = WorkspaceChain(members: [try workspace.member(.owner)], device: try v2(workspace, cap: .operatorRole))
        XCTAssertEqual(try acts.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey), .operatorRole)
        let viewer = WorkspaceChain(members: [try workspace.member(.viewer)], device: try v2(workspace, cap: .operatorRole))
        XCTAssertEqual(try viewer.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey), .viewer,
                       "A cap never raises a role")
    }

    func testVersion2ScopeIsCheckedAgainstTheMac() throws {
        let workspace = TestWorkspace()
        let deviceKey = workspace.device.publicIdentity.signingKey
        let mac = DeviceIdentity(name: "Mac").publicIdentity.signingKey, other = DeviceIdentity(name: "Other").publicIdentity.signingKey
        let chain = WorkspaceChain(members: [try workspace.member()],
                                   device: try v2(workspace, cap: .viewer, scope: .macs([RelayAuth.macID(of: mac)])))
        XCTAssertEqual(try chain.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey, macKey: mac), .viewer)
        XCTAssertThrowsError(try chain.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey,
                                              macKey: other)) { XCTAssertEqual($0 as? WorkspaceError, .outOfScope) }
    }

    func testVersion2FieldsAreSigned() throws {
        let workspace = TestWorkspace()
        let real = try v2(workspace, cap: .viewer)
        let raised = DeviceCertificate(workspaceID: real.workspaceID, memberID: real.memberID, deviceID: real.deviceID,
                                       signingKey: real.signingKey, name: real.name, issuedAt: real.issuedAt, signature: real.signature,
                                       kind: .assistant, accessCap: .operatorRole, macScope: .all)
        let stripped = DeviceCertificate(workspaceID: real.workspaceID, memberID: real.memberID, deviceID: real.deviceID,
                                         signingKey: real.signingKey, name: real.name, issuedAt: real.issuedAt, signature: real.signature)
        for device in [raised, stripped] {
            XCTAssertThrowsError(try WorkspaceChain(members: [try workspace.member()], device: device)
                .verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: workspace.device.publicIdentity.signingKey))
        }
    }

    func testAssistantsCannotBeOwnersOrAdminsAndScopesMustBeMacIDs() throws {
        let workspace = TestWorkspace()
        XCTAssertThrowsError(try v2(workspace, cap: .admin))
        XCTAssertThrowsError(try v2(workspace, cap: .viewer, scope: .macs(["not-a-mac-id"])))
        XCTAssertNoThrow(try v2(workspace, kind: .console, cap: .admin))
    }

    func testVersion2RoundTripsAndVersion1DecodesUnchanged() throws {
        let workspace = TestWorkspace()
        let v2Certificate = try v2(workspace, cap: .viewer, scope: .macs([String(repeating: "b", count: 64), String(repeating: "a", count: 64)]))
        XCTAssertEqual(v2Certificate.macScope, .macs([String(repeating: "a", count: 64), String(repeating: "b", count: 64)]), "Sorted")
        XCTAssertEqual(try JSONDecoder().decode(DeviceCertificate.self, from: JSONEncoder().encode(v2Certificate)), v2Certificate)
        let v1 = try workspace.deviceCertificate()
        let json = try JSONEncoder().encode(v1)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("accessCap"), "Version 1 stays as it was on the wire")
        XCTAssertEqual(try JSONDecoder().decode(DeviceCertificate.self, from: json), v1)
    }

    /// The exact text MacPeek Remote's server checks (cloud/src/crypto.ts, deviceV2Message).
    func testVersion2MessageText() throws {
        let text = try DeviceCertificate.messageV2(workspaceID: "ws_1", memberID: "m_1", deviceID: "d_1", signingKey: Data([1, 2, 3]),
                                                   name: "Claude Code", kind: .assistant, accessCap: .viewer, macScope: .all, issuedAt: 5)
        XCTAssertEqual(text, "macpeek-device-v2\nws_1\nm_1\nd_1\nAQID\nClaude Code\nassistant\nviewer\n*\n5")
    }

    func testChainVerifiesAndReturnsTheMemberRole() throws {
        let workspace = TestWorkspace()
        let chain = try workspace.chain(.operatorRole)
        XCTAssertEqual(try chain.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey,
                                        deviceKey: workspace.device.publicIdentity.signingKey), .operatorRole)
    }

    func testChainRefusesAnotherWorkspaceOrDevice() throws {
        let workspace = TestWorkspace(), other = TestWorkspace()
        let chain = try workspace.chain()
        let deviceKey = workspace.device.publicIdentity.signingKey
        XCTAssertThrowsError(try chain.verify(workspaceID: workspace.id, workspaceKey: other.publicKey, deviceKey: deviceKey)) {
            XCTAssertEqual($0 as? WorkspaceError, .invalidSignature)
        }
        XCTAssertThrowsError(try chain.verify(workspaceID: "ws_other", workspaceKey: workspace.publicKey, deviceKey: deviceKey)) {
            XCTAssertEqual($0 as? WorkspaceError, .wrongWorkspace)
        }
        XCTAssertThrowsError(try chain.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey,
                                              deviceKey: DeviceIdentity(name: "Thief").publicIdentity.signingKey)) {
            XCTAssertEqual($0 as? WorkspaceError, .wrongDevice)
        }
        // A device certificate signed by a key the workspace never certified.
        let forged = WorkspaceChain(members: [try workspace.member()],
                                    device: try workspace.deviceCertificate(memberPrivateKey: WorkspaceKeys.newPrivateKey()))
        XCTAssertThrowsError(try forged.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey))
    }

    func testRevokedDeviceOrMemberIsRefused() throws {
        let workspace = TestWorkspace()
        let chain = try workspace.chain()
        let deviceKey = workspace.device.publicIdentity.signingKey
        for revoked in [deviceKey, try WorkspaceKeys.publicKey(of: workspace.memberKey)] {
            XCTAssertThrowsError(try chain.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey,
                                                  revoked: [revoked])) {
                XCTAssertEqual($0 as? WorkspaceError, .revoked)
            }
        }
    }

    func testAdminsCertifyMembersButNotOwners() throws {
        let workspace = TestWorkspace()
        let adminKey = WorkspaceKeys.newPrivateKey(), memberKey = WorkspaceKeys.newPrivateKey()
        let admin = try workspace.member(.admin, id: "m_admin", key: WorkspaceKeys.publicKey(of: adminKey))
        let deviceKey = workspace.device.publicIdentity.signingKey
        func chain(_ role: WorkspaceRole, issuer: MemberCertificate) throws -> WorkspaceChain {
            let member = try workspace.member(role, id: "m_new", key: WorkspaceKeys.publicKey(of: memberKey), issuer: adminKey)
            return WorkspaceChain(members: [issuer, member],
                                  device: try workspace.deviceCertificate(memberID: "m_new", memberPrivateKey: memberKey))
        }
        XCTAssertEqual(try chain(.viewer, issuer: admin).verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey,
                                                                deviceKey: deviceKey), .viewer)
        XCTAssertThrowsError(try chain(.owner, issuer: admin).verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey,
                                                                     deviceKey: deviceKey)) {
            XCTAssertEqual($0 as? WorkspaceError, .issuerMayNotCertify)
        }
        let plainMember = try workspace.member(.operatorRole, id: "m_admin", key: WorkspaceKeys.publicKey(of: adminKey))
        XCTAssertThrowsError(try chain(.viewer, issuer: plainMember).verify(workspaceID: workspace.id,
                                                                            workspaceKey: workspace.publicKey, deviceKey: deviceKey)) {
            XCTAssertEqual($0 as? WorkspaceError, .issuerMayNotCertify)
        }
        let long = WorkspaceChain(members: [admin, admin, admin], device: try workspace.deviceCertificate())
        XCTAssertThrowsError(try long.verify(workspaceID: workspace.id, workspaceKey: workspace.publicKey, deviceKey: deviceKey)) {
            XCTAssertEqual($0 as? WorkspaceError, .chainTooLong)
        }
    }

    func testMessagesHaveOneReading() throws {
        let key = Data(repeating: 1, count: 32)
        XCTAssertEqual(try MemberCertificate.message(workspaceID: "ws_test", memberID: "m1", signingKey: key, role: .owner,
                                                     issuedAt: 1_700_000_000_000),
                       "macpeek-member-v1\nws_test\nm1\n\(key.base64EncodedString())\nowner\n1700000000000")
        XCTAssertThrowsError(try MemberCertificate.message(workspaceID: "ws\nx", memberID: "m1", signingKey: key, role: .owner,
                                                           issuedAt: 0)) {
            XCTAssertEqual($0 as? WorkspaceError, .invalidField)
        }
        let device = try DeviceCertificate.issue(workspaceID: "ws_test", memberID: "m1", deviceID: "d1", signingKey: key,
                                                 name: "Studio\nMac", issuedAt: 1, memberPrivateKey: WorkspaceKeys.newPrivateKey())
        XCTAssertEqual(device.name, "Studio Mac")
    }

    func testRevocationListsAreSignedAndOrdered() throws {
        let workspace = TestWorkspace()
        let list = try workspace.revocations(2, [Data(repeating: 2, count: 32), Data(repeating: 1, count: 32)])
        XCTAssertTrue(list.isValid(workspaceID: workspace.id, workspaceKey: workspace.publicKey))
        XCTAssertFalse(list.isValid(workspaceID: workspace.id, workspaceKey: TestWorkspace().publicKey))
        let shorter = RevocationList(workspaceID: list.workspaceID, sequence: list.sequence, revokedKeys: [list.revokedKeys[0]],
                                     signature: list.signature)
        XCTAssertFalse(shorter.isValid(workspaceID: workspace.id, workspaceKey: workspace.publicKey))
        let replayed = RevocationList(workspaceID: list.workspaceID, sequence: 3, revokedKeys: list.revokedKeys,
                                      signature: list.signature)
        XCTAssertFalse(replayed.isValid(workspaceID: workspace.id, workspaceKey: workspace.publicKey))
    }

    /// Signed with Node's Ed25519 (deterministic) from a private key of 32 bytes of 7; cloud/test checks the same values.
    func testSharedVectors() throws {
        let macKey = try XCTUnwrap(Data(base64Encoded: "6kpsY+KcUgq+9VB7Ey7F+ZVHdq6+vnuSQh7qaRRG0iw="))
        XCTAssertEqual(try WorkspaceKeys.publicKey(of: Data(repeating: 7, count: 32)), macKey)
        let claim = MacClaim(macKey: macKey, workspaceID: "ws_test", time: 1_700_000_000_000,
                             signature: try XCTUnwrap(Data(base64Encoded:
                                "pYygC3Z7VsMk34MaowUaS3/vmFyP4QkEKt2PCTV1n43yw0+A7GppQOM2KREQR0ZYa0bEvKcJP3zn5NwN+CgJAw==")))
        XCTAssertTrue(claim.isValid)
        XCTAssertFalse(MacClaim(macKey: macKey, workspaceID: "ws_other", time: claim.time, signature: claim.signature).isValid)
        let list = RevocationList(workspaceID: "ws_test", sequence: 3,
                                  revokedKeys: [Data(repeating: 1, count: 32), Data(repeating: 2, count: 32)],
                                  signature: try XCTUnwrap(Data(base64Encoded:
                                    "FGY2vzNieXMKoiNxjppuE7AaS4SFY5w+FdSF1uUHUKyzCxoWsQbxRRiJh0DW0gWFF9VdkjLZ9haCbKIP0fGyBw==")))
        XCTAssertTrue(list.isValid(workspaceID: "ws_test", workspaceKey: macKey))
    }

    func testClaimsAreTheMacsOwn() throws {
        let mac = DeviceIdentity(name: "Studio")
        let claim = try MacClaim.sign(by: mac, workspaceID: "ws_test", time: 1)
        XCTAssertTrue(claim.isValid)
        XCTAssertEqual(claim.macKey, mac.publicIdentity.signingKey)
        XCTAssertFalse(MacClaim(macKey: claim.macKey, workspaceID: "ws_test", time: 2, signature: claim.signature).isValid)
    }

    func testAGrantIsConsistentOnlyWithItsOwnKey() throws {
        let workspace = TestWorkspace()
        let grant = try workspace.grant()
        XCTAssertTrue(grant.isValid())
        let broken = WorkspaceGrant(workspaceID: workspace.id, workspaceKey: TestWorkspace().publicKey, name: "x", chain: grant.chain)
        XCTAssertFalse(broken.isValid())
    }

    func testHandshakeCarriesTheChain() throws {
        let workspace = TestWorkspace()
        let chain = try workspace.chain()
        let mac = DeviceIdentity(name: "Studio")
        var console = ConsoleHandshake(identity: workspace.device, chain: chain)
        var macSide = MacHandshake(identity: mac)
        let reply = try macSide.reply(to: console.hello())
        let finished = try console.finish(after: reply) { $0.isSameDevice(as: mac.publicIdentity) }
        var seen: WorkspaceChain?
        let accepted = try macSide.accept(finished.finish, trustChain: { identity, chain -> Bool in
            seen = chain
            return identity.isSameDevice(as: workspace.device.publicIdentity)
        })
        XCTAssertEqual(seen, chain)
        XCTAssertEqual(accepted.chain, chain)
        XCTAssertEqual(accepted.console.signingKey, workspace.device.publicIdentity.signingKey)
    }
}
