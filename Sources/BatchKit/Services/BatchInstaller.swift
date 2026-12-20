import Foundation
import MacPeekCore
import PrivilegedOpsKit

/// Checks and installs batch items. `SystemBatchInstaller` is the real one; tests pass fakes.
public protocol BatchInstalling: Sendable {
    /// Whether each item can be installed here, in order. An item may count on earlier ones (Ollama started by a
    /// Homebrew item before its models).
    func check(_ items: [BatchItem]) async -> [BatchItemCheck]
    /// Checks one item again just before it installs, against the Mac as it is now (free disk shrinks as a batch runs).
    func recheck(_ item: BatchItem) async -> BatchItemCheck
    /// Installs one item that `check` found ready.
    func install(_ item: BatchItem, progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult
}

public extension BatchInstalling {
    func recheck(_ item: BatchItem) async -> BatchItemCheck {
        await check([item]).first ?? BatchItemCheck(item: item, verdict: .ready)
    }
}

public enum BatchInstallResult: Equatable, Sendable {
    case done
    /// Done, with something the person should know ("Installed as administrator. The Mac needs a restart to finish.").
    case doneWithNote(String)
    /// Why, in a sentence, and the last lines the tool printed when there are any.
    case failed(String, output: String? = nil)
}

/// What the installer needs to know about this Mac and where its tools are.
public struct BatchEnvironment: Sendable {
    public var brew: ExecutableLocator
    public var docker: ExecutableLocator
    public var podman: ExecutableLocator
    public var npm: ExecutableLocator
    public var memoryBytes: @Sendable () -> UInt64
    /// Free space on the volume of the home folder, or nil when it can't be read.
    public var freeDiskBytes: @Sendable () -> UInt64?

    public init(brew: ExecutableLocator, docker: ExecutableLocator, podman: ExecutableLocator,
                npm: ExecutableLocator = ExecutableLocator(candidates: AdminTools.npmCandidates),
                memoryBytes: @escaping @Sendable () -> UInt64, freeDiskBytes: @escaping @Sendable () -> UInt64?) {
        self.brew = brew
        self.docker = docker
        self.podman = podman
        self.npm = npm
        self.memoryBytes = memoryBytes
        self.freeDiskBytes = freeDiskBytes
    }

    public static let standard = BatchEnvironment(
        brew: ExecutableLocator(candidates: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]),
        docker: .standard("docker", extra: ["/Applications/Docker.app/Contents/Resources/bin/docker", "~/.orbstack/bin/docker", "~/.rd/bin/docker"]),
        podman: .standard("podman", extra: ["/opt/podman/bin/podman"]),
        memoryBytes: { ProcessInfo.processInfo.physicalMemory },
        freeDiskBytes: { SystemBatchInstaller.freeDiskBytes() })
}

/// Installs with each tool's own command, run directly with a fixed argument list (never a shell, never `sudo`, input
/// closed so nothing can wait for a password). Homebrew, npm and the container engine run as the person's own user.
/// What needs administrator rights goes to `admin` (macpeek-agent's root helper), which is nil in MacPeek.app and
/// refuses unless the Mac's admin turned admin installs on.
public struct SystemBatchInstaller: BatchInstalling {
    /// Kept free after everything a batch downloads, so a batch never fills the disk.
    public static let diskMargin: UInt64 = 5_000_000_000

    private let environment: BatchEnvironment
    private let quick: CommandRunning
    private let long: CommandRunning
    private let ollama: OllamaControlling
    private let sleep: @Sendable (UInt64) async -> Void
    private let admin: AdminRunning?

    public init(environment: BatchEnvironment = .standard, quick: CommandRunning = ShellCommand(timeout: 60),
                long: CommandRunning = ShellCommand(timeout: 4 * 3600), ollama: OllamaControlling = SystemOllamaClient(),
                admin: AdminRunning? = nil,
                sleep: @escaping @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }) {
        self.environment = environment
        self.quick = quick
        self.long = long
        self.ollama = ollama
        self.admin = admin
        self.sleep = sleep
    }

    /// Why an item that needs administrator rights cannot install here.
    public static let adminOff =
        "Needs administrator rights, and admin installs are off on this Mac. Its admin can turn them on: sudo macpeek-agent set admin-installs on"

    private func adminAvailable() async -> Bool {
        guard let admin else { return false }
        return await admin.isAvailable()
    }

    // MARK: Commands

    static func brewArguments(brew: String, _ arguments: [String]) -> [String] {
        ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1", "HOMEBREW_NO_INSTALL_CLEANUP=1",
         brew] + arguments
    }

    static func brewList(_ item: BatchItem) -> [String] {
        item.kind == .brewCask ? ["list", "--cask", "--versions", item.name] : ["list", "--formula", "--versions", item.name]
    }

    static func brewInstall(_ item: BatchItem, upgrade: Bool = false) -> [String] {
        [upgrade ? "upgrade" : "install", item.kind == .brewCask ? "--cask" : "--formula", item.name]
    }

    static func npmInstall(npm: String, name: String) -> [String] {
        ["PATH=\((npm as NSString).deletingLastPathComponent):/usr/bin:/bin:/usr/sbin:/sbin", "npm_config_update_notifier=false",
         "npm_config_fund=false", "npm_config_audit=false", npm, "install", "--global", "\(name)@latest"]
    }

    static func brewService(_ item: BatchItem) -> [String] { ["services", "start", item.name] }

    // MARK: Check

    public func check(_ items: [BatchItem]) async -> [BatchItemCheck] {
        await check(items, ollamaMayStart: false)
    }

    /// Just before installing, Ollama may still be starting from an earlier item: installing waits for it, so only the
    /// Mac's resources and what is already installed decide.
    public func recheck(_ item: BatchItem) async -> BatchItemCheck {
        await check([item], ollamaMayStart: true).first ?? BatchItemCheck(item: item, verdict: .ready)
    }

    /// Whether `bytes` fit in `free` with `diskMargin` left over, without overflowing on any value a console sends.
    static func fits(_ bytes: UInt64, in free: UInt64) -> Bool {
        free >= diskMargin && free - diskMargin >= bytes
    }

    private func check(_ items: [BatchItem], ollamaMayStart: Bool) async -> [BatchItemCheck] {
        var results: [BatchItemCheck] = []
        var freeDisk = environment.freeDiskBytes()
        let memory = environment.memoryBytes()
        var ollamaRunning: Bool?
        var ollamaModels: Set<String>?
        for item in items {
            if let problem = BatchValidation.problem(with: item) {
                results.append(BatchItemCheck(item: item, verdict: .blocked, reason: problem))
                continue
            }
            if item.requirements.memoryBytes > 0, item.requirements.memoryBytes > memory {
                results.append(BatchItemCheck(item: item, verdict: .blocked,
                                              reason: "Needs \(Self.gb(item.requirements.memoryBytes)) of memory; this Mac has \(Self.gb(memory))."))
                continue
            }
            let verdict: BatchItemCheck
            switch item.kind {
            case .brewFormula, .brewCask:
                guard let brew = environment.brew.locate() else {
                    verdict = BatchItemCheck(item: item, verdict: .blocked, reason: "Homebrew isn't installed on this Mac.")
                    break
                }
                let output = try? await quick.run("/usr/bin/env", Self.brewArguments(brew: brew, Self.brewList(item)))
                let installed = output.map { $0.status == 0 && !$0.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
                verdict = BatchItemCheck(item: item, verdict: installed && !item.startService && !item.upgrade ? .installed : .ready)
            case .ollamaModel:
                if ollamaRunning == nil { ollamaRunning = await ollama.isRunning() }
                let startedEarlier = results.contains {
                    $0.item.kind == .brewFormula && $0.item.name == "ollama" && $0.item.startService && $0.verdict != .blocked
                }
                guard ollamaRunning == true || startedEarlier || ollamaMayStart else {
                    verdict = BatchItemCheck(item: item, verdict: .blocked,
                                             reason: "Ollama isn't running. Add Homebrew “ollama” with Start as a service before it.")
                    break
                }
                if ollamaModels == nil, ollamaRunning == true { ollamaModels = try? await ollama.installedModels() }
                let installed = ollamaModels?.contains(OllamaNames.normalized(item.name)) ?? false
                verdict = BatchItemCheck(item: item, verdict: installed ? .installed : .ready)
            case .containerImage:
                guard let engine = environment.docker.locate() ?? environment.podman.locate() else {
                    verdict = BatchItemCheck(item: item, verdict: .blocked, reason: "No container engine (Docker, OrbStack or Podman) is installed.")
                    break
                }
                let output = try? await quick.run(engine, ["image", "inspect", "--format", "{{.Id}}", item.name])
                verdict = BatchItemCheck(item: item, verdict: output?.status == 0 ? .installed : .ready)
            case .macOSUpdate:
                // Whether the update is still listed is Software Update's to say when it installs: listing asks Apple's
                // servers and takes a while.
                verdict = await adminAvailable() ? BatchItemCheck(item: item, verdict: .ready)
                                                 : BatchItemCheck(item: item, verdict: .blocked, reason: Self.adminOff)
            case .npmGlobal:
                verdict = environment.npm.locate() == nil
                    ? BatchItemCheck(item: item, verdict: .blocked, reason: "npm isn't installed in /opt/homebrew/bin or /usr/local/bin.")
                    : BatchItemCheck(item: item, verdict: .ready)
            }
            if verdict.verdict == .ready, item.requirements.diskBytes > 0, let free = freeDisk {
                guard Self.fits(item.requirements.diskBytes, in: free) else {
                    results.append(BatchItemCheck(item: item, verdict: .blocked,
                                                  reason: "Needs \(Self.gb(item.requirements.diskBytes)) of disk space; \(Self.gb(free)) is free."))
                    continue
                }
                freeDisk = free - item.requirements.diskBytes
            }
            results.append(verdict)
        }
        return results
    }

    // MARK: Install

    public func install(_ item: BatchItem, progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult {
        if let problem = BatchValidation.problem(with: item) { return .failed(problem) }
        switch item.kind {
        case .brewFormula, .brewCask: return await installBrew(item, progress: progress)
        case .ollamaModel: return await pullModel(item, progress: progress)
        case .containerImage: return await pullImage(item, progress: progress)
        case .macOSUpdate: return await asAdministrator(item, progress: progress)
        case .npmGlobal: return await installNpm(item, progress: progress)
        }
    }

    /// Hands the item to the admin helper, which checks the Mac's own switch again before it runs anything.
    private func asAdministrator(_ item: BatchItem, upgrade: Bool? = nil,
                                 progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult {
        guard let admin, await admin.isAvailable(), var task = item.adminTask else { return .failed(Self.adminOff) }
        if let upgrade, task.kind == .brewCask { task = AdminTask(kind: .brewCask, name: task.name, upgrade: upgrade) }
        await progress(nil, "As administrator")
        let result = await admin.run(task, requestedBy: "a MacPeek Remote batch") { line in await progress(nil, line) }
        if Task.isCancelled { return .failed("Cancelled.", output: result.output) }
        return result.ok ? .doneWithNote("As administrator: \(result.message)") : .failed(result.message, output: result.output)
    }

    private func installNpm(_ item: BatchItem, progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult {
        guard let npm = environment.npm.locate() else { return .failed("npm isn't installed in /opt/homebrew/bin or /usr/local/bin.") }
        await progress(nil, "Installing with npm")
        let output: CommandOutput
        do {
            output = try await long.run("/usr/bin/env", Self.npmInstall(npm: npm, name: item.name))
        } catch {
            return .failed(error is CancellationError || (error as? CommandError) == .cancelled ? "Cancelled." : "npm did not finish.")
        }
        guard output.status != 0 else { return .done }
        let text = (output.stdout + "\n" + output.stderr).lowercased()
        if text.contains("eacces") || text.contains("eperm") || text.contains("permission denied") {
            // npm's global folder belongs to root (Node from nodejs.org): only the admin helper can write there.
            guard await adminAvailable() else {
                return .failed("npm's global folder isn't writable by this Mac's user. " + Self.adminOff,
                               output: Self.tail(output.stdout + "\n" + output.stderr))
            }
            return await asAdministrator(item, progress: progress)
        }
        let task = AdminTask(kind: .npmGlobal, name: item.name)
        return .failed(AdminOutcome.failure(task, output: text), output: Self.tail(output.stdout + "\n" + output.stderr))
    }

    private func installBrew(_ item: BatchItem, progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult {
        guard let brew = environment.brew.locate() else { return .failed("Homebrew isn't installed on this Mac.") }
        var upgrade = false
        if item.upgrade {
            let listed = try? await quick.run("/usr/bin/env", Self.brewArguments(brew: brew, Self.brewList(item)))
            upgrade = listed.map { $0.status == 0 && !$0.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        }
        await progress(nil, upgrade ? "Upgrading with Homebrew" : "Installing with Homebrew")
        let output: CommandOutput
        do {
            output = try await long.run("/usr/bin/env", Self.brewArguments(brew: brew, Self.brewInstall(item, upgrade: upgrade)))
        } catch {
            return .failed(error is CancellationError || (error as? CommandError) == .cancelled ? "Cancelled." : "Homebrew did not finish.")
        }
        guard output.status == 0 else {
            if item.kind == .brewCask, Self.needsPassword(output), await adminAvailable() {
                return await asAdministrator(item, upgrade: upgrade, progress: progress)
            }
            return .failed(Self.brewFailure(item, output: output), output: Self.tail(output.stdout + "\n" + output.stderr))
        }
        if item.startService {
            await progress(nil, "Starting \(item.name)")
            let service = try? await quick.run("/usr/bin/env", Self.brewArguments(brew: brew, Self.brewService(item)))
            guard service?.status == 0 else {
                return .failed("Installed, but Homebrew could not start \(item.name) as a service.",
                               output: service.flatMap { Self.tail($0.stdout + "\n" + $0.stderr) })
            }
        }
        return .done
    }

    /// A fixed message picked by what Homebrew said; its own text is never shown.
    static func needsPassword(_ output: CommandOutput) -> Bool {
        let text = (output.stdout + "\n" + output.stderr).lowercased()
        return text.contains("sudo") || text.contains("password") || text.contains("administrator")
    }

    static func brewFailure(_ item: BatchItem, output: CommandOutput) -> String {
        let text = (output.stdout + "\n" + output.stderr).lowercased()
        if needsPassword(output) {
            return "\(item.name) needs an administrator password to install, and admin installs are off on this Mac. Its admin can turn them on: sudo macpeek-agent set admin-installs on"
        }
        if text.contains("no available formula") || text.contains("no cask with this name") || text.contains("no formulae or casks found") {
            return "Homebrew has no package named \(item.name)."
        }
        if text.contains("could not resolve host") || text.contains("failed to download") || text.contains("curl:") {
            return "The download failed. Check this Mac's internet connection."
        }
        return "Homebrew could not install \(item.name)."
    }

    private func pullModel(_ item: BatchItem, progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult {
        // Ollama started by an earlier item can take a few seconds to answer.
        var running = await ollama.isRunning()
        var waited = 0
        while !running, waited < 15 {
            await sleep(1_000_000_000)
            waited += 1
            running = await ollama.isRunning()
        }
        guard running else { return .failed(OllamaError.notRunning.localizedDescription) }
        do {
            try await ollama.pull(item.name) { fraction, status in await progress(fraction, Self.ollamaStatus(status, fraction)) }
            return .done
        } catch is CancellationError {
            return .failed("Cancelled.")
        } catch let error as OllamaError {
            return .failed(error.localizedDescription)
        } catch {
            return .failed("The download from Ollama stopped. Check this Mac's internet connection.")
        }
    }

    static func ollamaStatus(_ status: String, _ fraction: Double?) -> String {
        if status.hasPrefix("pulling"), let fraction { return "Downloading \(Int((fraction * 100).rounded(.down)))%" }
        if status.hasPrefix("pulling") { return "Downloading" }
        if status.contains("verifying") { return "Checking the download" }
        if status == "success" { return "Done" }
        return "Preparing"
    }

    private func pullImage(_ item: BatchItem, progress: @escaping @Sendable (Double?, String?) async -> Void) async -> BatchInstallResult {
        guard let engine = environment.docker.locate() ?? environment.podman.locate() else {
            return .failed("No container engine (Docker, OrbStack or Podman) is installed.")
        }
        await progress(nil, "Pulling the image")
        let output: CommandOutput
        do {
            output = try await long.run(engine, ["pull", item.name])
        } catch {
            return .failed("The image download did not finish.")
        }
        guard output.status == 0 else {
            let text = output.stderr.lowercased()
            if text.contains("cannot connect") || text.contains("is the docker daemon running") {
                return .failed("The container engine isn't running on this Mac.", output: Self.tail(output.stderr))
            }
            if text.contains("not found") || text.contains("manifest unknown") || text.contains("denied") {
                return .failed("The registry has no image \(item.name), or it needs a sign-in.", output: Self.tail(output.stderr))
            }
            return .failed("Could not pull \(item.name).", output: Self.tail(output.stderr))
        }
        return .done
    }

    // MARK: Helpers

    /// The last `lines` non-empty lines of a tool's output, at most `characters` long, or nil when it printed nothing.
    /// Shown only to the account's own devices, over the end-to-end encrypted session.
    static func tail(_ text: String, lines: Int = 40, characters: Int = 4_000) -> String? {
        let kept = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !kept.isEmpty else { return nil }
        let joined = kept.suffix(lines).joined(separator: "\n")
        return joined.count > characters ? "…" + String(joined.suffix(characters)) : joined
    }

    static func gb(_ bytes: UInt64) -> String {
        let value = Double(bytes) / 1_000_000_000
        return value >= 10 ? "\(Int(value.rounded())) GB" : String(format: "%.1f GB", value)
    }

    public static func freeDiskBytes() -> UInt64? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #if os(macOS)
        // A background service (macpeek-agent) is told 0 here; then the free space below is used.
        if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]),
           let capacity = ImportantUsageCapacity.reported(values.volumeAvailableCapacityForImportantUsage,
                                                          free: values.volumeAvailableCapacity.map { Int64($0) }) {
            return UInt64(capacity)
        }
        #endif
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: home.path),
              let free = attributes[.systemFreeSize] as? NSNumber else { return nil }
        return free.uint64Value
    }
}
