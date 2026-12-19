import Foundation

/// Every utility MacPeek knows about, in launcher order. A utility moves from `.comingSoon` to
/// `.available` in the same change that ships its module.
public enum UtilityCatalog {
    public static let portPeek = UtilityInfo(
        id: "portpeek", name: "PortPeek", question: "What is using port 3000?",
        tagline: "See what's using your ports.",
        summary: "Lists listening TCP and UDP ports with the process behind each one, and frees a port by safely terminating its owner: graceful first, force kill only when you confirm.",
        icon: "network", category: .everyday, availability: .available,
        reads: ["Listening sockets and the processes that own them, for your user account (via lsof)"],
        permissions: ["None to view. You can terminate only processes your user owns."]
    )
    public static let displayPeek = UtilityInfo(
        id: "displaypeek", name: "DisplayPeek", question: "What display configuration am I actually running?",
        tagline: "Know exactly how your displays are configured.",
        summary: "Shows each connected display's panel resolution, \"looks like\" resolution, refresh rate and scaling, plus anything else macOS reports about it, with one-click copy. Details macOS does not report are left out, never guessed.",
        icon: "display", category: .everyday, availability: .available,
        reads: ["Display properties from macOS (via system_profiler), only while DisplayPeek is open"],
        permissions: ["None"]
    )
    public static let usbPeek = UtilityInfo(
        id: "usbpeek", name: "USBPeek", question: "What is connected, and at what speed?",
        tagline: "See what's connected to your Mac.",
        summary: "Lists connected USB devices as a tree with vendor and the link speed macOS reports, plus the status of your Thunderbolt / USB4 ports. Serial numbers are never read.",
        icon: "cable.connector", category: .everyday, availability: .available,
        reads: ["USB devices from the I/O registry (ioreg) and Thunderbolt port status (system_profiler), only while USBPeek is open",
                "Bluetooth devices (system_profiler) and battery levels macOS reports for them (system_profiler, and ioreg when it has none), never their addresses"],
        permissions: ["None"]
    )
    public static let netPeek = UtilityInfo(
        id: "netpeek", name: "NetPeek", question: "Is my network connection actually healthy?",
        tagline: "Understand your network connection.",
        summary: "Shows your active interface, IP addresses, router and DNS servers, Wi-Fi signal details where macOS allows, and, only when you press Run checks, whether your router and DNS servers answer pings. Measured facts are kept apart from inference.",
        icon: "wifi", category: .everyday, availability: .available,
        reads: ["Network configuration (route, scutil, networksetup) and Wi-Fi details (system_profiler) while NetPeek is open; pings to your router and DNS servers only when you press Run checks"],
        permissions: ["None. macOS hides the Wi-Fi network name from apps without Location access, and MacPeek does not request it."]
    )
    public static let sleepPeek = UtilityInfo(
        id: "sleeppeek", name: "SleepPeek", question: "Why isn't my Mac sleeping?",
        tagline: "Find out why your Mac isn't sleeping.",
        summary: "Read-only diagnostics: active sleep assertions and the processes behind them, plus recent wake times and reasons. Verified facts are kept apart from inference.",
        icon: "moon.zzz", category: .everyday, availability: .available,
        reads: ["Power-management assertions and settings (pmset); the sleep/wake log only when you ask for it"],
        permissions: ["None"]
    )
    public static let memoryPeek = UtilityInfo(
        id: "memorypeek", name: "MemoryPeek", question: "Is my Mac actually running out of memory?",
        tagline: "See whether your Mac is short of memory.",
        summary: "Leads with memory pressure, the number that says whether your Mac is short of RAM, then shows how memory is split (app memory, wired, compressed, cached files, free), how much has been moved to disk, and which processes use the most. It explains the numbers instead of offering to \"free\" memory.",
        icon: "memorychip", category: .everyday, availability: .available,
        reads: ["System memory statistics and memory pressure (host_statistics64 and sysctl), only while MemoryPeek is open; memory pressure once when the launcher opens",
                "The memory footprint of processes your user can inspect (libproc), only while MemoryPeek is open"],
        permissions: ["None. Other users' processes, including some macOS services, are not listed."]
    )
    public static let cpuPeek = UtilityInfo(
        id: "cpupeek", name: "CPUPeek", question: "What is making my Mac slow or hot right now?",
        tagline: "See how busy your CPU is, and what's keeping it busy.",
        summary: "Samples overall and per-core CPU use and the processes using the most CPU while it is open, and shows the load average and whether macOS reports it is slowing the CPU to cool down. Values are labelled as sampled, and sampling stops as soon as you leave it.",
        icon: "speedometer", category: .everyday, availability: .available,
        reads: ["Per-core CPU load (host_processor_info), the load average and macOS's thermal state, only while CPUPeek is open; the load average and thermal state once when the launcher opens",
                "CPU time of processes your user can inspect (libproc), only while CPUPeek is open",
                "Temperatures (the HID event system on Apple silicon, the SMC on Intel), fan speeds and whole-Mac power (the SMC, read-only), through interfaces Apple does not document, loaded only if present, only while CPUPeek is open"],
        permissions: ["None. Other users' processes, including some macOS services, are not listed."]
    )
    public static let fileLockPeek = UtilityInfo(
        id: "filelockpeek", name: "FileLockPeek", question: "What process is using this file?",
        tagline: "Find what's holding a file open.",
        summary: "Choose a file or folder (or drop one in) and see which of your processes have it open, locked, or as their working directory. Ending a holder is optional and uses the same safe-termination checks as PortPeek; nothing is ever terminated by default.",
        icon: "lock.doc", category: .developer, availability: .available,
        reads: ["Open files of processes owned by your user (via lsof), only for the path you choose, only when you scan"],
        permissions: ["None to scan. Other users' processes are not listed, and you can terminate only processes your user owns."]
    )
    public static let processPeek = UtilityInfo(
        id: "processpeek", name: "ProcessPeek", question: "What exactly is this process?",
        tagline: "Inspect a process and its relationships.",
        summary: "Shows how a process was launched, its parent, user, start time, command line, CPU and memory, the listening ports of your own processes, and its children. Ending a process is optional and uses the same safe-termination checks as PortPeek. Deliberately not an Activity Monitor replacement.",
        icon: "cpu", category: .developer, availability: .available,
        reads: ["The process list (ps); a process's command line and listening ports only when you open it. Helper processes are grouped under their app by name (Settings ▸ Group app helper processes)"],
        permissions: ["None to inspect. Some details are unavailable for other users' processes, and you can terminate only processes your user owns."]
    )
    public static let diskPeek = UtilityInfo(
        id: "diskpeek", name: "DiskPeek", question: "Which app is using my disk right now?",
        tagline: "See which processes are hitting your disk, and how full each drive is.",
        summary: "Shows how full each local drive is, including the space macOS can free by itself, and samples per-process disk reads and writes while it is open, clearly labelled as sampled. It stops as soon as you leave it.",
        icon: "internaldrive", category: .developer, availability: .available,
        reads: ["Capacity and free space of local drives (the mount table and Foundation volume information), only while DiskPeek is open",
                "Per-process disk I/O counters (libproc) for processes your user can inspect, only while DiskPeek is open"],
        permissions: ["None. Other users' processes are not shown, and DiskPeek never looks inside your folders."]
    )
    public static let envPeek = UtilityInfo(
        id: "envpeek", name: "EnvPeek", question: "What environment variables does this environment see?",
        tagline: "Inspect and search environment variables.",
        summary: "Search variables, inspect PATH and copy NAME=value. Variables are labelled by where they come from, so a per-process value is never presented as global.",
        icon: "terminal", category: .developer, availability: .available,
        reads: ["MacPeek's own environment and, where macOS permits, the environment of one process whose PID you enter"],
        permissions: ["None. Values are shown on screen only and never logged."]
    )
    public static let dnsPeek = UtilityInfo(
        id: "dnspeek", name: "DNSPeek", question: "Which DNS servers is my Mac using, and do they respond?",
        tagline: "Inspect DNS configuration and resolver behavior.",
        summary: "Read-only view of the active interface, resolver configuration and DNS servers, with lookup latency measured on request. It never changes DNS settings.",
        icon: "server.rack", category: .developer, availability: .available,
        reads: ["The system resolver configuration (scutil --dns); DNS lookups only when you press Run lookup"],
        permissions: ["None"]
    )

    public static let soundPeek = UtilityInfo(
        id: "soundpeek", name: "SoundPeek", question: "Why is my audio going to the wrong place?",
        tagline: "See your audio devices and control the default output.",
        summary: "Lists your audio input and output devices with the current defaults, connection type, sample rate and channels. You can pick a default device, and on the default output device move a volume slider and mute it when the device allows it. It never records or listens to audio, and values a device doesn't report are shown as unavailable.",
        icon: "speaker.wave.2", category: .everyday, availability: .available,
        reads: ["Audio device properties from Core Audio (names, connection, formats, volume and mute); device changes while SoundPeek is open"],
        permissions: ["None. SoundPeek never opens an audio stream, so macOS never asks for Microphone access."]
    )
    public static let updatePeek = UtilityInfo(
        id: "updatepeek", name: "UpdatePeek", question: "What updates are available?",
        tagline: "See and install macOS, Homebrew and npm updates.",
        summary: "Shows your macOS version and build, the updates macOS lists, and outdated Homebrew packages and global npm packages, with Check All to ask them at once. Update or Update All upgrades Homebrew and npm packages as you; macOS updates, and apps whose installer needs your password, install with macOS's own password dialog while Settings ▸ Updates allows it. It never claims your Mac is up to date: it only reports what those tools say.",
        icon: "arrow.triangle.2.circlepath", category: .everyday, availability: .available,
        reads: ["The macOS version and build; macOS's own Software Update record (/Library/Preferences/com.apple.SoftwareUpdate.plist); `softwareupdate --list` only when you press Check, which asks Apple's update servers; `brew outdated` (read-only, no brew update) only when you press Check; `npm outdated -g` only when you press Check, which asks the npm registry",
                "Only when you press Update, Update All or Install: `brew upgrade <package>` and `npm install -g <package>@latest` as you; `softwareupdate --install`, and a cask or npm update that needs it, with administrator rights through macOS's password dialog"],
        permissions: ["None to read. Administrator rights only for the one update you confirm, through macOS's own password dialog, which MacPeek never sees; turn this off in Settings ▸ Updates."]
    )

    public static let gpuPeek = UtilityInfo(
        id: "gpupeek", name: "GPUPeek", question: "How busy are my GPU and Neural Engine, and who is using them?",
        tagline: "See GPU load, GPU memory and Neural Engine activity.",
        summary: "Shows how busy the GPU is and how much memory it is using, as its driver reports it, which processes have the GPU open and how much GPU time each used, and on Apple silicon the power the CPU, GPU and Neural Engine draw. macOS reports no Neural Engine utilization to apps, so its power draw is shown instead, labelled as such.",
        icon: "cpu.fill", category: .everyday, availability: .available,
        reads: ["GPU statistics and GPU clients from the I/O registry (ioreg), only while GPUPeek is open",
                "On Apple silicon, macOS's energy counters (IOReport, an undocumented interface loaded only if present), only while GPUPeek is open",
                "GPU and Neural Engine temperatures (the HID event system, undocumented, loaded only if present), only while GPUPeek is open"],
        permissions: ["None. No administrator rights are needed or asked for."]
    )
    public static let containerPeek = UtilityInfo(
        id: "containerpeek", name: "ContainerPeek", question: "Which containers and VMs are running, and what are they costing me?",
        tagline: "See your containers and VMs, their ports and what they use.",
        summary: "Lists Docker and Podman containers with their published ports, Compose project, CPU and memory, and lets you start, stop, restart, pause or remove one after checking it is still the same container. It also lists Lima, Colima, Tart and Parallels virtual machines, and the hypervisor processes running on your Mac with the CPU and memory macOS counts for them.",
        icon: "shippingbox", category: .developer, availability: .available,
        reads: ["Containers and their resource use from the docker and podman tools you have installed (ps and stats), only while ContainerPeek is open",
                "Virtual machines from limactl, colima, tart and prlctl when installed, only while ContainerPeek is open",
                "CPU time and memory of hypervisor processes your user can inspect (libproc), only while ContainerPeek is open",
                "A container's last log lines only when you ask for them"],
        permissions: ["None. Actions run the engine's own start, stop, restart, pause, unpause or rm command as your user, after you confirm; rm never removes volumes or images."]
    )
    public static let modelPeek = UtilityInfo(
        id: "modelpeek", name: "ModelPeek", question: "Which local LLMs are loaded, and how much memory and GPU are they using?",
        tagline: "See your local LLM runners and their models, and unload or delete Ollama and LM Studio models.",
        summary: "Finds Ollama, LM Studio, MLX, llama.cpp and llamafile processes, shows which models they have loaded, and how much memory, CPU and GPU each runner uses. Loaded models come from the runner's own local API where it has one (Ollama, LM Studio) and from its command line otherwise. Lists the models Ollama and LM Studio have downloaded, and unloads or deletes one after you confirm.",
        icon: "brain", category: .developer, availability: .available,
        reads: ["The process list (ps), only while ModelPeek is open; of a runner's command line only the model argument is used, never shown or stored",
                "Memory and CPU time of runner processes your user can inspect (libproc), and their GPU time (ioreg)",
                "Ollama's and LM Studio's local APIs on 127.0.0.1 (ports 11434 and 1234); nothing leaves your Mac",
                "LM Studio's model list from its lms tool (sizes, and where a model's files are when you delete one)"],
        permissions: ["None. Unloading and deleting go through Ollama's and LM Studio's own interfaces; LM Studio files go to the Trash."]
    )

    public static let cleanPeek = UtilityInfo(
        id: "cleanpeek", name: "CleanPeek", question: "What can I delete safely to free up space?",
        tagline: "See what can be removed safely, and free up space.",
        summary: "Scans for caches, logs, developer files (Xcode, simulators, package caches, old node_modules), installers, unused apps and the files apps left behind, iPhone backups, large and old files, and duplicates. Each item says what it is and why it is safe or worth a look; safe items are ticked for you, your own files never are. It shows how much space you get back before you clean. Caches and build files are deleted, everything else goes to the Trash, and every clean is logged.",
        icon: "sparkles", category: .everyday, availability: .available,
        reads: ["Sizes of folders in your Library (caches, logs, developer files, app support files) and of your home folder outside Library, only when you scan",
                "Spotlight's last-opened dates for apps and large files, the list of running apps (ps), and `xcrun simctl`, `tmutil listlocalsnapshots` and `docker system df` when installed",
                "With Full Disk Access only: the Trash, Mail's attachment copies and iPhone backups"],
        permissions: ["None to scan your own folders. Full Disk Access, if you grant it, adds the Trash, Mail attachments and iPhone backups. Nothing needs administrator rights; apps installed for all users are shown but not removed."]
    )

    public static let all: [UtilityInfo] = [
        portPeek, displayPeek, usbPeek, netPeek, sleepPeek, memoryPeek, cpuPeek,
        fileLockPeek, processPeek, diskPeek, cleanPeek, envPeek, dnsPeek,
        soundPeek, updatePeek, gpuPeek, containerPeek, modelPeek,
    ]

    public static func info(for id: String) -> UtilityInfo? { all.first { $0.id == id } }
}
