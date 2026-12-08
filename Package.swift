// swift-tools-version:5.9
import PackageDescription

// Minimum supported macOS is declared here, explicitly (SMAppService / MenuBar APIs need 13+).
//
// Layout (see docs/architecture.md):
//   MacPeekCore  shared, UI-free services every utility reuses (process inspection, safe termination,
//                permissions, command execution, utility catalog + enable/disable selection)
//   <Name>Kit    one UI-free library per utility (models, parsers, services) — unit-testable anywhere
//   RemoteCrypto    pairing (code + matching words), device identities and the encrypted session for MacPeek Remote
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
        // The `macpeek` command. Its binary is macpeek-cli: a target or binary named `macpeek` collides with `MacPeek` on
        // case-insensitive disks. build-app.sh installs it as Contents/Helpers/macpeek.
        .executable(name: "macpeek-cli", targets: ["MacPeekCLI"]),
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
        .library(name: "VitalsKit", targets: ["VitalsKit"]),
        .library(name: "SensorsKit", targets: ["SensorsKit"]),
        .library(name: "RemoteCrypto", targets: ["RemoteCrypto"]),
        .library(name: "BatchKit", targets: ["BatchKit"]),
        .library(name: "RemoteProtocol", targets: ["RemoteProtocol"]),
        .library(name: "RemoteAgent", targets: ["RemoteAgent"]),
        .library(name: "PeekKit", targets: ["PeekKit"]),
        .library(name: "MacPeekPluginKit", targets: ["MacPeekPluginKit"]),
        .library(name: "HomeKit", targets: ["HomeKit"]),
        .library(name: "LookKit", targets: ["LookKit"]),
        .library(name: "ControlTools", targets: ["ControlTools"]),
        .library(name: "ControlKit", targets: ["ControlKit"]),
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
        .target(name: "UpdatePeekKit", dependencies: ["MacPeekCore"], path: "Sources/UpdatePeekKit"),
        .target(name: "MemoryPeekKit", dependencies: ["MacPeekCore"], path: "Sources/MemoryPeekKit"),
        .target(name: "CPUPeekKit", dependencies: ["MacPeekCore"], path: "Sources/CPUPeekKit"),
        .target(name: "ContainerPeekKit", dependencies: ["MacPeekCore"], path: "Sources/ContainerPeekKit"),
        .target(name: "GPUPeekKit", dependencies: ["MacPeekCore"], path: "Sources/GPUPeekKit"),
        .target(name: "ModelPeekKit", dependencies: ["MacPeekCore", "GPUPeekKit"], path: "Sources/ModelPeekKit"),
        .target(name: "RemoteCrypto", dependencies: cryptoTargetDependencies, path: "Sources/RemoteCrypto"),
        // The background monitor's logic: alerts, the 24-hour history, the menu-bar readout and grouping helper processes
        // under their app. UI-free; the app samples, VitalsKit decides.
        .target(name: "VitalsKit", dependencies: ["MacPeekCore", "MemoryPeekKit", "CPUPeekKit"], path: "Sources/VitalsKit"),
        // Temperatures, fans and power (HID event system and SMC, read-only). Decoding is tested anywhere.
        .target(name: "SensorsKit", path: "Sources/SensorsKit"),
        .target(name: "BatchKit", dependencies: ["MacPeekCore"], path: "Sources/BatchKit"),
        .target(name: "RemoteProtocol", dependencies: ["RemoteCrypto", "MacPeekCore", "PortPeekKit", "ProcessPeekKit", "ContainerPeekKit",
                                                       "BatchKit", "ModelPeekKit"],
                path: "Sources/RemoteProtocol"),
        .target(
            name: "RemoteAgent",
            dependencies: ["RemoteCrypto", "RemoteProtocol", "MacPeekCore", "CPUPeekKit", "MemoryPeekKit", "DiskPeekKit",
                           "NetPeekKit", "PortPeekKit", "ProcessPeekKit", "SleepPeekKit", "DNSPeekKit", "USBPeekKit",
                           "ContainerPeekKit", "GPUPeekKit", "ModelPeekKit", "VitalsKit", "SensorsKit", "BatchKit"],
            path: "Sources/RemoteAgent"
        ),
        // Peeks (plugins): manifest, declarative cards, the stdio protocol, permissions, the store and the process runner.
        .target(name: "PeekKit", dependencies: ["MacPeekCore"] + cryptoTargetDependencies, path: "Sources/PeekKit"),
        // The Home screen: the 4-column widget grid, its layout engine and storage.
        .target(name: "HomeKit", dependencies: ["PeekKit"], path: "Sources/HomeKit"),
        // MacPeek's MCP server: tools, the per-group policy, approvals, the activity log and the local control socket.
        .target(name: "ControlKit", dependencies: ["PeekKit"], path: "Sources/ControlKit"),
        // Themes, accents, menu-bar looks and status colours as data (the app turns them into SwiftUI colours).
        .target(name: "LookKit", path: "Sources/LookKit"),
        // The MCP tools themselves: built-in peeks (via RemoteAgent's readers and safe actions), settings, Home and peeks.
        .target(name: "ControlTools",
                dependencies: ["ControlKit", "PeekKit", "HomeKit", "LookKit", "RemoteAgent", "MacPeekCore", "PortPeekKit", "ProcessPeekKit",
                               "ContainerPeekKit", "VitalsKit"],
                path: "Sources/ControlTools"),
        // The `macpeek` command: `macpeek mcp` for agents, plus status, ports, kill and peek new|validate|preview|install.
        .executableTarget(name: "MacPeekCLI", dependencies: ["ControlKit", "PeekKit"], path: "Sources/MacPeekCLI"),
        // The built-in peeks' Home widgets, drawn as cards from the same readers as MacPeek Remote and MCP.
        .target(name: "HomeWidgets",
                dependencies: ["PeekKit", "RemoteAgent", "MacPeekCore", "CPUPeekKit", "MemoryPeekKit", "DiskPeekKit", "NetPeekKit",
                               "GPUPeekKit", "ContainerPeekKit", "ModelPeekKit", "SensorsKit", "VitalsKit", "USBPeekKit", "DNSPeekKit",
                               "ProcessPeekKit", "PortPeekKit", "SleepPeekKit"],
                path: "Sources/HomeWidgets"),
        // The one-file kit a peek is written with (copied into each new peek by `macpeek peek new`).
        .target(name: "MacPeekPluginKit", path: "Sources/MacPeekPluginKit"),
        // A tiny peek built with the kit; PeekKitTests runs it to check both ends of the protocol.
        .executableTarget(name: "macpeek-example-peek", dependencies: ["MacPeekPluginKit"], path: "Sources/ExamplePeek"),
        // SwiftUI/AppKit app. macOS only (files are guarded with #if os(macOS)).
        .executableTarget(
            name: "MacPeek",
            dependencies: ["MacPeekCore", "PortPeekKit", "FileLockPeekKit", "DisplayPeekKit", "USBPeekKit", "SleepPeekKit",
                           "ProcessPeekKit", "DiskPeekKit", "EnvPeekKit", "DNSPeekKit", "NetPeekKit",
                           "SoundPeekKit", "UpdatePeekKit", "MemoryPeekKit", "CPUPeekKit", "ContainerPeekKit", "GPUPeekKit",
                           "ModelPeekKit", "VitalsKit", "SensorsKit", "RemoteAgent", "RemoteCrypto", "PeekKit", "HomeKit", "ControlKit", "ControlTools", "LookKit", "HomeWidgets",
                           "RemoteProtocol"] + sparkleTargetDependencies,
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
        .testTarget(name: "UpdatePeekKitTests", dependencies: ["UpdatePeekKit", "MacPeekCore"], path: "Tests/UpdatePeekKitTests"),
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
        .testTarget(name: "VitalsKitTests", dependencies: ["VitalsKit", "MemoryPeekKit", "CPUPeekKit", "MacPeekCore"],
                    path: "Tests/VitalsKitTests"),
        .testTarget(name: "SensorsKitTests", dependencies: ["SensorsKit"], path: "Tests/SensorsKitTests"),
        .testTarget(name: "BatchKitTests", dependencies: ["BatchKit", "MacPeekCore"], path: "Tests/BatchKitTests"),
        .testTarget(name: "PeekKitTests", dependencies: ["PeekKit", "MacPeekCore", "macpeek-example-peek"], path: "Tests/PeekKitTests"),
        .testTarget(name: "HomeKitTests", dependencies: ["HomeKit", "PeekKit"], path: "Tests/HomeKitTests"),
        .testTarget(name: "ControlKitTests", dependencies: ["ControlKit", "PeekKit"], path: "Tests/ControlKitTests"),
        .testTarget(name: "ControlToolsTests",
                    dependencies: ["ControlTools", "ControlKit", "PeekKit", "HomeKit", "LookKit", "RemoteAgent", "MacPeekCore", "PortPeekKit",
                                   "ProcessPeekKit", "ContainerPeekKit", "CPUPeekKit", "MemoryPeekKit", "DiskPeekKit", "NetPeekKit", "SleepPeekKit",
                                   "macpeek-example-peek", "MacPeekCLI"],
                    path: "Tests/ControlToolsTests"),
        .testTarget(name: "HomeWidgetsTests",
                    dependencies: ["HomeWidgets", "PeekKit", "RemoteAgent", "MacPeekCore", "CPUPeekKit", "PortPeekKit", "ProcessPeekKit"],
                    path: "Tests/HomeWidgetsTests"),
        .testTarget(name: "LookKitTests", dependencies: ["LookKit"], path: "Tests/LookKitTests"),
        .testTarget(name: "RemoteCryptoTests", dependencies: ["RemoteCrypto"], path: "Tests/RemoteCryptoTests"),
        .testTarget(name: "RemoteProtocolTests", dependencies: ["RemoteProtocol", "RemoteCrypto", "MacPeekCore", "PortPeekKit",
                                                       "ProcessPeekKit"], path: "Tests/RemoteProtocolTests"),
        .testTarget(
            name: "RemoteAgentTests",
            dependencies: ["RemoteAgent", "RemoteCrypto", "RemoteProtocol", "MacPeekCore", "CPUPeekKit", "MemoryPeekKit",
                           "DiskPeekKit", "NetPeekKit", "PortPeekKit", "ProcessPeekKit", "SleepPeekKit", "DNSPeekKit",
                           "USBPeekKit", "ContainerPeekKit", "GPUPeekKit", "ModelPeekKit", "VitalsKit", "SensorsKit", "BatchKit"],
            path: "Tests/RemoteAgentTests"
        ),
    ]
)
