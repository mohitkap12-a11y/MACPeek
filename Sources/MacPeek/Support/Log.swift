#if os(macOS)
import os

/// Local-only logging via the unified log. Nothing leaves the machine.
/// One category per utility (`MacPeek.<Name>`); never log secrets, clipboard contents or device serials.
enum Log {
    private static let subsystem = "app.macpeek.MacPeek"
    static let app = Logger(subsystem: subsystem, category: "MacPeek")
    static let portPeek = Logger(subsystem: subsystem, category: "MacPeek.PortPeek")
    static let fileLockPeek = Logger(subsystem: subsystem, category: "MacPeek.FileLockPeek")
    static let displayPeek = Logger(subsystem: subsystem, category: "MacPeek.DisplayPeek")
    static let usbPeek = Logger(subsystem: subsystem, category: "MacPeek.USBPeek")
    static let sleepPeek = Logger(subsystem: subsystem, category: "MacPeek.SleepPeek")
    static let processPeek = Logger(subsystem: subsystem, category: "MacPeek.ProcessPeek")
    static let diskPeek = Logger(subsystem: subsystem, category: "MacPeek.DiskPeek")
    static let cleanPeek = Logger(subsystem: subsystem, category: "MacPeek.CleanPeek")
    static let memoryPeek = Logger(subsystem: subsystem, category: "MacPeek.MemoryPeek")
    static let cpuPeek = Logger(subsystem: subsystem, category: "MacPeek.CPUPeek")
    static let netPeek = Logger(subsystem: subsystem, category: "MacPeek.NetPeek")
    static let dnsPeek = Logger(subsystem: subsystem, category: "MacPeek.DNSPeek")
    // SoundPeek never logs device names, IDs or UIDs.
    static let soundPeek = Logger(subsystem: subsystem, category: "MacPeek.SoundPeek")
    static let updatePeek = Logger(subsystem: subsystem, category: "MacPeek.UpdatePeek")
    // ContainerPeek never logs container logs; ModelPeek never logs command lines.
    static let containerPeek = Logger(subsystem: subsystem, category: "MacPeek.ContainerPeek")
    static let gpuPeek = Logger(subsystem: subsystem, category: "MacPeek.GPUPeek")
    static let modelPeek = Logger(subsystem: subsystem, category: "MacPeek.ModelPeek")
    // EnvPeek deliberately never logs variable names or values, only that a read failed.
    static let envPeek = Logger(subsystem: subsystem, category: "MacPeek.EnvPeek")
    static let vitals = Logger(subsystem: subsystem, category: "MacPeek.Vitals")
}
#endif
