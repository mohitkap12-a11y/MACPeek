#if os(macOS)
import Foundation
import Darwin
import AgentServiceKit
import PrivilegedOpsKit

/// `macpeek-agent admin-helper`: the root helper launchd runs while admin installs are on (docs/admin-installs.md).
/// It listens on a socket only the agent's user can open, checks that the program connecting is the installed
/// `macpeek-agent` running as that user, and runs nothing but `PrivilegedOpsKit`'s fixed tasks, after reading the
/// root-only policy file again.
enum AdminHelper {
    static func run(paths: AgentPaths) -> Int32 {
        let log: @Sendable (String) -> Void = { line in
            let stamp = ISO8601DateFormatter().string(from: Date())
            print("\(stamp) [admin] \(line)")
        }
        guard geteuid() == 0 else { log("must run as root (launchd runs it)"); return 77 }
        // A window left by a helper that stopped halfway closes first.
        SudoWindowFile.close()

        // Off, or no valid user: stay idle without a socket, so launchd does not restart it in a loop.
        var policy = AdminPolicy.load(from: paths.adminPolicyFile)
        while policy?.enabled != true || policy.flatMap({ getpwnam($0.user) }) == nil {
            log("admin installs are off; waiting (sudo macpeek-agent set admin-installs on)")
            sleep(60)
            policy = AdminPolicy.load(from: paths.adminPolicyFile)
        }
        guard let policy, let entry = getpwnam(policy.user) else { return 1 }
        let uid = entry.pointee.pw_uid
        let policyFile = paths.adminPolicyFile
        let binary = paths.binary

        let executor = AdminExecutor(
            policy: { AdminHelperSystem.trustedPolicy(policyFile) },
            tools: { AdminHelperSystem.tools(owner: uid) },
            openSudoWindow: { SudoWindowFile.open(user: $0) },
            closeSudoWindow: { SudoWindowFile.close() },
            runStep: { step, isCancelled in AdminStepProcess.run(step, isCancelled: isCancelled) },
            log: log)
        let server = AdminSocketServer(path: paths.adminSocket, ownerUID: uid,
                                       authorize: { PeerCheck.problem(fd: $0, uid: uid, binary: binary) }, executor: executor)
        do { try server.bind() } catch { log("cannot listen on \(paths.adminSocket): \(error)"); return 1 }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, { _ in
                SudoWindowFile.close()
                exit(0)
            })
        }
        log("listening for \(policy.user) on \(paths.adminSocket)")
        server.serve()
        server.stop()
        return 0
    }
}

#endif
