// macpeek-admin-helper: MacPeek.app's root helper for admin installs (docs/admin-installs.md). It lives inside
// MacPeek.app (Contents/MacOS) and runs only after the person turns on Settings ▸ Remote Management ▸ Allow admin
// installs and an administrator approves it in System Settings ▸ General ▸ Login Items, where it shows as a MacPeek
// background item. Turning the switch off unregisters it, so it stops and no longer starts at boot.
//
// It runs nothing but PrivilegedOpsKit's fixed tasks (macOS updates, Homebrew casks and npm packages that need
// administrator rights), the same code as `macpeek-agent admin-helper`, for a peer that passes every check in
// `AppHelperPeer`. Off macOS it does nothing.
#if os(macOS)
import Foundation
import Darwin
import Security
import AgentServiceKit
import PrivilegedOpsKit

setvbuf(stdout, nil, _IOLBF, 0)

let log: @Sendable (String) -> Void = { line in
    print("\(ISO8601DateFormatter().string(from: Date())) [admin] \(line)")
}

guard geteuid() == 0 else {
    log("must run as root (launchd runs it once Allow admin installs is on)")
    exit(77)
}

/// The bundled helper's fixed places.
enum AppHelper {
    static let appIdentifier = "app.macpeek.MacPeek"
    static let socket = "/var/run/app.macpeek.MacPeek.admin.sock"
    /// The admin group: only its members can open the socket at all.
    static let adminGroup: gid_t = 80
    static let turnedOff = "Admin installs are off in MacPeek. Turn them on in MacPeek ▸ Settings ▸ Remote Management ▸ Allow admin installs."
}

/// The user of the connection being served: one connection at a time, so one value.
final class CurrentPeer: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (user: String, uid: uid_t)?
    var current: (user: String, uid: uid_t)? { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ new: (user: String, uid: uid_t)?) { lock.lock(); value = new; lock.unlock() }
}

/// Who may ask: an administrator of this Mac, running the MacPeek.app this helper came in, signed by the same team.
enum AppHelperPeer {
    /// MacPeek's own executable, next to this helper in Contents/MacOS.
    static var appBinary: String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(getpid(), &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let helper = (String(cString: buffer) as NSString).resolvingSymlinksInPath
        return ((helper as NSString).deletingLastPathComponent as NSString).appendingPathComponent("MacPeek")
    }

    /// This helper's team, or nil for an unsigned (local) build.
    static let teamIdentifier: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    /// Why the peer may not ask, or nil when it may. Records the peer's user for the task.
    static func problem(fd: Int32, peer: CurrentPeer) -> String? {
        peer.set(nil)
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return "could not read who connected" }
        guard uid != 0, let entry = getpwuid(uid) else { return "user \(uid) may not ask" }
        let user = String(cString: entry.pointee.pw_name)
        guard isAdministrator(user, primaryGroup: entry.pointee.pw_gid) else { return "\(user) is not an administrator of this Mac" }
        guard let appBinary else { return "could not find MacPeek next to the helper" }
        if let problem = PeerCheck.problem(fd: fd, uid: uid, binary: appBinary) { return problem }
        if let problem = signatureProblem(fd: fd) { return problem }
        peer.set((user, uid))
        return nil
    }

    static func isAdministrator(_ user: String, primaryGroup: gid_t) -> Bool {
        if primaryGroup == AppHelper.adminGroup { return true }
        var count: Int32 = 64
        var groups = [Int32](repeating: 0, count: Int(count))
        while getgrouplist(user, Int32(bitPattern: primaryGroup), &groups, &count) == -1 {
            guard count < 4096 else { return false }
            count *= 2
            groups = [Int32](repeating: 0, count: Int(count))
        }
        return groups.prefix(Int(count)).contains(Int32(bitPattern: AppHelper.adminGroup))
    }

    /// The connecting process must be signed as MacPeek by this helper's team. An unsigned local build checks the path only.
    static func signatureProblem(fd: Int32) -> String? {
        guard let team = teamIdentifier else { return nil }
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return "could not read the peer's signature" }
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else {
            return "could not read the peer's signature"
        }
        let text = "identifier \"\(AppHelper.appIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return "could not build the signature check"
        }
        guard SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return "the program is not MacPeek signed by its developer" }
        return nil
    }
}

// A window left by a helper that stopped halfway closes first.
SudoWindowFile.close()

let peer = CurrentPeer()
let executor = AdminExecutor(
    // Registered and running is the switch: MacPeek unregisters this helper when admin installs are turned off.
    policy: { peer.current.map { AdminPolicy(enabled: true, user: $0.user) } },
    tools: { AdminHelperSystem.tools(owner: peer.current?.uid ?? 0) },
    openSudoWindow: { SudoWindowFile.open(user: $0) },
    closeSudoWindow: { SudoWindowFile.close() },
    runStep: { step, isCancelled in AdminStepProcess.run(step, isCancelled: isCancelled) },
    log: log,
    turnedOffMessage: AppHelper.turnedOff)
let server = AdminSocketServer(path: AppHelper.socket, ownerUID: 0, groupID: AppHelper.adminGroup, mode: 0o660,
                               authorize: { AppHelperPeer.problem(fd: $0, peer: peer) }, executor: executor)
do { try server.bind() } catch {
    log("cannot listen on \(AppHelper.socket): \(error)")
    exit(1)
}
for sig in [SIGTERM, SIGINT] {
    signal(sig, { _ in
        SudoWindowFile.close()
        unlink(AppHelper.socket)
        exit(0)
    })
}
log("listening on \(AppHelper.socket)" + (AppHelperPeer.teamIdentifier == nil ? " (unsigned build: the peer's path is checked, not its signature)" : ""))
server.serve()
server.stop()
#else
print("macpeek-admin-helper runs on macOS only.")
#endif
