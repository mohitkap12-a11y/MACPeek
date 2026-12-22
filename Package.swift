// swift-tools-version:5.9
import PackageDescription

// Minimum supported macOS is declared here, explicitly (SMAppService / MenuBar APIs need 13+).
//
// Layout (see docs/architecture.md):
//   MacPeekCore  shared, UI-free services every utility reuses (process inspection, safe termination,
//                permissions, command execution, utility catalog + enable/disable selection)
//   <Name>Kit    one UI-free library per utility (models, parsers, services) — unit-testable anywhere
//   RemoteCrypto    pairing (code + matching words), device identities and the encrypted session for MacPeek Remote
//   RunbookKit      runs saved scripts (runbooks) sent from MacPeek Remote Ultra, one at a time, with a time limit
//   BatchKit        installs Homebrew packages, Ollama models and container images in batches sent from MacPeek Remote
//   RemoteProtocol  the messages a MacPeek Remote console and agent exchange
//   RemoteAgent     serves the Kits to paired consoles; off unless Remote management is switched on
//   MacPeek      the menu-bar app: shell (launcher/router/settings), SharedUI and per-utility views
// Sparkle (the only third-party dependency) powers in-app updates and exists only in the macOS app. It is declared
// only when the manifest is evaluated on macOS so the Linux core-logic CI job never resolves it. The release workflow
// signs updates with the sign_update tool from this same package, so the version here is the only one to maintain.
#if os(macOS)
let sparkleDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
]
let sparkleTargetDependencies: [Target.Dependency] = [.product(name: "Sparkle", package: "Sparkle")]
#else
let sparkleDependencies: [Package.Dependency] = []
let sparkleTargetDependencies: [Target.Dependency] = []
#endif

// RemoteCrypto uses CryptoKit, which exists only on Apple platforms. On Linux (the core-logic CI job) it uses Apple's
// swift-crypto, which has the same API. Like Sparkle, it is declared only for the platform that needs it, so macOS
// builds neither declare nor fetch it.
#if os(Linux)
let cryptoDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-crypto.git", exact: "3.12.5"),
]
let cryptoTargetDependencies: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let cryptoDependencies: [Package.Dependency] = []
let cryptoTargetDependencies: [Target.Dependency] = []
#endif

let package = Package(
    name: "MacPeek",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MacPeek", targets: ["MacPeek"]),
        .library(name: "MacPeekCore", targets: ["MacPeekCore"]),
        .library(name: "PortPeekKit", targets: ["PortPeekKit"]),
        .library(name: "FileLockPeekKit", targets: ["FileLockPeekKit"]),
        .library(name: "DisplayPeekKit", targets: ["DisplayPeekKit"]),
        .library(name: "USBPeekKit", targets: ["USBPeekKit"]),
        .library(name: "SleepPeekKit", targets: ["SleepPeekKit"]),
        .library(name: "ProcessPeekKit", targets: ["ProcessPeekKit"]),
        .library(name: "DiskPeekKit", targets: ["DiskPeekKit"]),
        .library(name: "EnvPeekKit", targets: ["EnvPeekKit"]),
        .library(name: "DNSPeekKit", targets: ["DNSPeekKit"]),
        .library(name: "NetPeekKit", targets: ["NetPeekKit"]),
        .library(name: "SoundPeekKit", targets: ["SoundPeekKit"]),
        .library(name: "UpdatePeekKit", targets: ["UpdatePeekKit"]),
        .library(name: "MemoryPeekKit", targets: ["MemoryPeekKit"]),
        .library(name: "CPUPeekKit", targets: ["CPUPeekKit"]),
        .library(name: "ContainerPeekKit", targets: ["ContainerPeekKit"]),
        .library(name: "GPUPeekKit", targets: ["GPUPeekKit"]),
        .library(name: "ModelPeekKit", targets: ["ModelPeekKit"]),
        .library(name: "CleanPeekKit", targets: ["CleanPeekKit"]),
        .library(name: "VitalsKit", targets: ["VitalsKit"]),
        .library(name: "SensorsKit", targets: ["SensorsKit"]),
        .library(name: "RemoteCrypto", targets: ["RemoteCrypto"]),
        .library(name: "PrivilegedOpsKit", targets: ["PrivilegedOpsKit"]),
        .library(name: "BatchKit", targets: ["BatchKit"]),
        .library(name: "RunbookKit", targets: ["RunbookKit"]),
        .library(name: "RemoteProtocol", targets: ["RemoteProtocol"]),
        .library(name: "RemoteAgent", targets: ["RemoteAgent"]),
        .library(name: "AgentServiceKit", targets: ["AgentServiceKit"]),
        // The headless agent for labs and fleets: curl -fsSL https://macpeekapp.com/install.sh | sudo sh
        .executable(name: "macpeek-agent", targets: ["MacPeekAgent"]),
        // MacPeek.app's root helper for admin installs, bundled in Contents/MacOS and off by default (docs/admin-installs.md).
        .executable(name: "macpeek-admin-helper", targets: ["MacPeekAdminHelper"]),
    ],
    dependencies: sparkleDependencies + cryptoDependencies,
    targets: [
        .target(name: "MacPeekCore", path: "Sources/MacPeekCore"),
        .target(name: "PortPeekKit", dependencies: ["MacPeekCore"], path: "Sources/PortPeekKit"),
        .target(name: "FileLockPeekKit", dependencies: ["MacPeekCore"], path: "Sources/FileLockPeekKit"),
        .target(name: "DisplayPeekKit", dependencies: ["MacPeekCore"], path: "Sources/DisplayPeekKit"),
        .target(name: "USBPeekKit", dependencies: ["MacPeekCore"], path: "Sources/USBPeekKit"),
        .target(name: "SleepPeekKit", dependencies: ["MacPeekCore"], path: "Sources/SleepPeekKit"),
        .target(name: "ProcessPeekKit", dependencies: ["MacPeekCore", "PortPeekKit"], path: "Sources/ProcessPeekKit"),
        .target(name: "DiskPeekKit", dependencies: ["MacPeekCore"], path: "Sources/DiskPeekKit"),
        .target(name: "EnvPeekKit", dependencies: ["MacPeekCore"], path: "Sources/EnvPeekKit"),
        .target(name: "DNSPeekKit", dependencies: ["MacPeekCore"], path: "Sources/DNSPeekKit"),
        .target(name: "NetPeekKit", dependencies: ["MacPeekCore", "DNSPeekKit"], path: "Sources/NetPeekKit"),
        .target(name: "SoundPeekKit", dependencies: ["MacPeekCore"], path: "Sources/SoundPeekKit"),
        .target(name: "UpdatePeekKit", dependencies: ["MacPeekCore", "PrivilegedOpsKit"], path: "Sources/UpdatePeekKit"),
        .target(name: "MemoryPeekKit", dependencies: ["MacPeekCore"], path: "Sources/MemoryPeekKit"),
        .target(name: "CPUPeekKit", dependencies: ["MacPeekCore"], path: "Sources/CPUPeekKit"),
        .target(name: "ContainerPeekKit", dependencies: ["MacPeekCore"], path: "Sources/ContainerPeekKit"),
        .target(name: "GPUPeekKit", dependencies: ["MacPeekCore"], path: "Sources/GPUPeekKit"),
        .target(name: "ModelPeekKit", dependencies: ["MacPeekCore", "GPUPeekKit"], path: "Sources/ModelPeekKit"),
        // What can be removed safely and removing it (caches, developer files, unused apps, large files, duplicates).
        // UI-free and tested on Linux; hashing uses CryptoKit, or swift-crypto on Linux.
        .target(name: "CleanPeekKit", dependencies: ["MacPeekCore"] + cryptoTargetDependencies, path: "Sources/CleanPeekKit"),
        .target(name: "RemoteCrypto", dependencies: cryptoTargetDependencies, path: "Sources/RemoteCrypto"),
        // The background monitor's logic: alerts, the 24-hour history, the menu-bar readout and grouping helper processes
        // under their app. UI-free; the app samples, VitalsKit decides.
        .target(name: "VitalsKit", dependencies: ["MacPeekCore", "MemoryPeekKit", "CPUPeekKit"], path: "Sources/VitalsKit"),
        // Temperatures, fans and power (HID event system and SMC, read-only). Decoding is tested anywhere.
        .target(name: "SensorsKit", path: "Sources/SensorsKit"),
        // The fixed list of things that may run with administrator rights, their checks and exact commands, shared by
        // macpeek-agent's root helper and UpdatePeek (docs/admin-installs.md). UI-free, tested on Linux.
        .target(name: "PrivilegedOpsKit", path: "Sources/PrivilegedOpsKit"),
        .target(name: "BatchKit", dependencies: ["MacPeekCore", "PrivilegedOpsKit"], path: "Sources/BatchKit"),
        // Saved scripts from MacPeek Remote: validation, the fingerprint check and running them in their own process group.
        // UI-free and tested on Linux; hashing uses CryptoKit, or swift-crypto on Linux.
        .target(name: "RunbookKit", dependencies: cryptoTargetDependencies, path: "Sources/RunbookKit"),
        .target(name: "RemoteProtocol", dependencies: ["RemoteCrypto", "MacPeekCore", "PortPeekKit", "ProcessPeekKit", "ContainerPeekKit",
                                                       "BatchKit", "ModelPeekKit", "UpdatePeekKit", "CleanPeekKit", "RunbookKit"],
                path: "Sources/RemoteProtocol"),
        .target(
            name: "RemoteAgent",
            dependencies: ["RemoteCrypto", "RemoteProtocol", "MacPeekCore", "CPUPeekKit", "MemoryPeekKit", "DiskPeekKit",
                           "NetPeekKit", "PortPeekKit", "ProcessPeekKit", "SleepPeekKit", "DNSPeekKit", "USBPeekKit",
                           "ContainerPeekKit", "GPUPeekKit", "ModelPeekKit", "VitalsKit", "SensorsKit", "BatchKit", "UpdatePeekKit",
                           "CleanPeekKit", "RunbookKit"],
            path: "Sources/RemoteAgent"
        ),
        // The headless agent's logic: settings, identity file, command line, launchd job, status, doctor and its own
        // history and alerts. UI-free and tested on Linux; the macOS-only part is the MacPeekAgent executable.
        .target(
            name: "AgentServiceKit",
            dependencies: ["RemoteAgent", "RemoteCrypto", "RemoteProtocol", "MacPeekCore", "CPUPeekKit", "MemoryPeekKit", "NetPeekKit",
                           "SensorsKit", "VitalsKit", "PrivilegedOpsKit"],
            path: "Sources/AgentServiceKit"
        ),
        // `macpeek-agent`: the command and the daemon launchd runs (docs/agent.md). Its commands do nothing off macOS.
        .executableTarget(
            name: "MacPeekAgent",
            dependencies: ["AgentServiceKit", "RemoteAgent", "RemoteCrypto", "RemoteProtocol", "PrivilegedOpsKit", "BatchKit", "CleanPeekKit", "VitalsKit", "RunbookKit"],
            path: "Sources/MacPeekAgent"
        ),
        // `macpeek-admin-helper`: MacPeek.app's admin-installs helper, registered with SMAppService only when the person
        // turns admin installs on. It shares AgentServiceKit's helper code with `macpeek-agent admin-helper`.
        .executableTarget(
            name: "MacPeekAdminHelper",
            dependencies: ["AgentServiceKit", "PrivilegedOpsKit"],
            path: "Sources/MacPeekAdminHelper"
        ),
        // SwiftUI/AppKit app. macOS only (files are guarded with #if os(macOS)).
        .executableTarget(
            name: "MacPeek",
            dependencies: ["MacPeekCore", "PortPeekKit", "FileLockPeekKit", "DisplayPeekKit", "USBPeekKit", "SleepPeekKit",
                           "ProcessPeekKit", "DiskPeekKit", "EnvPeekKit", "DNSPeekKit", "NetPeekKit",
                           "SoundPeekKit", "UpdatePeekKit", "MemoryPeekKit", "CPUPeekKit", "ContainerPeekKit", "GPUPeekKit",
                           "ModelPeekKit", "VitalsKit", "SensorsKit", "RemoteAgent", "RemoteCrypto",
                           "RemoteProtocol", "PrivilegedOpsKit", "AgentServiceKit", "BatchKit", "CleanPeekKit", "RunbookKit"] + sparkleTargetDependencies,
            path: "Sources/MacPeek"
        ),
        .testTarget(name: "MacPeekCoreTests", dependencies: ["MacPeekCore"], path: "Tests/MacPeekCoreTests"),
        .testTarget(
            name: "FileLockPeekKitTests",
            dependencies: ["FileLockPeekKit", "MacPeekCore"],
            path: "Tests/FileLockPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "PortPeekKitTests",
            dependencies: ["PortPeekKit", "MacPeekCore"],
            path: "Tests/PortPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "DisplayPeekKitTests",
            dependencies: ["DisplayPeekKit", "MacPeekCore"],
            path: "Tests/DisplayPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "USBPeekKitTests",
            dependencies: ["USBPeekKit", "MacPeekCore"],
            path: "Tests/USBPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "SleepPeekKitTests",
            dependencies: ["SleepPeekKit", "MacPeekCore"],
            path: "Tests/SleepPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "ProcessPeekKitTests",
            dependencies: ["ProcessPeekKit", "PortPeekKit", "MacPeekCore"],
            path: "Tests/ProcessPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "DiskPeekKitTests", dependencies: ["DiskPeekKit", "MacPeekCore"], path: "Tests/DiskPeekKitTests"),
        .testTarget(name: "MemoryPeekKitTests", dependencies: ["MemoryPeekKit", "MacPeekCore"], path: "Tests/MemoryPeekKitTests"),
        .testTarget(name: "CPUPeekKitTests", dependencies: ["CPUPeekKit", "MacPeekCore"], path: "Tests/CPUPeekKitTests"),
        .testTarget(name: "EnvPeekKitTests", dependencies: ["EnvPeekKit"], path: "Tests/EnvPeekKitTests"),
        .testTarget(
            name: "DNSPeekKitTests",
            dependencies: ["DNSPeekKit", "MacPeekCore"],
            path: "Tests/DNSPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "NetPeekKitTests",
            dependencies: ["NetPeekKit", "DNSPeekKit", "MacPeekCore"],
            path: "Tests/NetPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "SoundPeekKitTests", dependencies: ["SoundPeekKit", "MacPeekCore"], path: "Tests/SoundPeekKitTests"),
        .testTarget(name: "RunbookKitTests", dependencies: ["RunbookKit"], path: "Tests/RunbookKitTests"),
        .testTarget(name: "PrivilegedOpsKitTests", dependencies: ["PrivilegedOpsKit"], path: "Tests/PrivilegedOpsKitTests"),
        .testTarget(name: "UpdatePeekKitTests", dependencies: ["UpdatePeekKit", "MacPeekCore", "PrivilegedOpsKit"], path: "Tests/UpdatePeekKitTests"),
        .testTarget(
            name: "ContainerPeekKitTests",
            dependencies: ["ContainerPeekKit", "MacPeekCore"],
            path: "Tests/ContainerPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "GPUPeekKitTests",
            dependencies: ["GPUPeekKit", "MacPeekCore"],
            path: "Tests/GPUPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "ModelPeekKitTests",
            dependencies: ["ModelPeekKit", "GPUPeekKit", "MacPeekCore"],
            path: "Tests/ModelPeekKitTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "CleanPeekKitTests", dependencies: ["CleanPeekKit", "MacPeekCore"], path: "Tests/CleanPeekKitTests"),
        .testTarget(name: "VitalsKitTests", dependencies: ["VitalsKit", "MemoryPeekKit", "CPUPeekKit", "MacPeekCore"],
                    path: "Tests/VitalsKitTests"),
        .testTarget(name: "SensorsKitTests", dependencies: ["SensorsKit"], path: "Tests/SensorsKitTests"),
        .testTarget(name: "BatchKitTests", dependencies: ["BatchKit", "MacPeekCore", "PrivilegedOpsKit"], path: "Tests/BatchKitTests"),
        .testTarget(name: "RemoteCryptoTests", dependencies: ["RemoteCrypto"], path: "Tests/RemoteCryptoTests"),
        .testTarget(name: "RemoteProtocolTests", dependencies: ["RemoteProtocol", "RemoteCrypto", "MacPeekCore", "PortPeekKit",
                                                       "ProcessPeekKit"], path: "Tests/RemoteProtocolTests"),
        .testTarget(
            name: "AgentServiceKitTests",
            dependencies: ["AgentServiceKit", "RemoteAgent", "RemoteCrypto", "RemoteProtocol", "MacPeekCore", "CPUPeekKit",
                           "MemoryPeekKit", "NetPeekKit", "SensorsKit", "VitalsKit", "PrivilegedOpsKit"],
            path: "Tests/AgentServiceKitTests"
        ),
        .testTarget(
            name: "RemoteAgentTests",
            dependencies: ["RemoteAgent", "RemoteCrypto", "RemoteProtocol", "MacPeekCore", "CPUPeekKit", "MemoryPeekKit",
                           "DiskPeekKit", "NetPeekKit", "PortPeekKit", "ProcessPeekKit", "SleepPeekKit", "DNSPeekKit",
                           "USBPeekKit", "ContainerPeekKit", "GPUPeekKit", "ModelPeekKit", "VitalsKit", "SensorsKit", "BatchKit", "UpdatePeekKit",
                           "CleanPeekKit", "RunbookKit"],
            path: "Tests/RemoteAgentTests"
        ),
    ]
)
