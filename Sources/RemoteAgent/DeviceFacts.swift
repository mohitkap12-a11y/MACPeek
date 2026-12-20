import Foundation
import RemoteProtocol

/// General facts this Mac gives MacPeek Remote's service when it connects to the relay and with a join request (see
/// docs/privacy.md, "What the service keeps about your devices"): what runs here and its version, macOS, the chip
/// family, the update channel and which switches are on. Nothing else: no name, host name, address, model identifier,
/// user name, process, file or reading. The service checks each field against a tight pattern and drops the rest.
public struct DeviceFacts: Equatable, Sendable {
    /// MacPeek.app's hidden opt-in to preview builds (UpdaterService); never set for the agent.
    public static let previewBuildsKey = "receivePreviewBuilds"
    /// `MacServices.app` or `MacServices.agent`.
    public var host: String
    /// "2.6.0", without the agent's "agent " prefix.
    public var version: String
    public var osVersion: String
    /// "Apple M2 Pro" or "Intel"; nil when it could not be read.
    public var chip: String?
    /// "stable" or "beta".
    public var channel: String
    public var switches: [String: Bool]

    public init(host: String, version: String, settings: RemoteSettings, previewBuilds: Bool = false,
                osVersion: String = DeviceFacts.currentOSVersion(), chipBrand: String? = DeviceFacts.chipBrand()) {
        self.host = host
        self.version = version.hasPrefix("agent ") ? String(version.dropFirst("agent ".count)) : version
        self.osVersion = osVersion
        self.chip = Self.chipFamily(chipBrand)
        self.channel = previewBuilds || self.version.contains("-") ? "beta" : "stable"
        var switches = ["actions": settings.allowActions, "installs": settings.allowInstalls,
                        "tunnels": settings.tunnels.mode != .off, "anywhere": settings.allowFromAnywhere]
        switches["adminInstalls"] = settings.allowAdminInstalls
        switches["runbooks"] = settings.allowRunbooks
        self.switches = switches
    }

    /// As the JSON object the relay's `auth` message and the join request carry under `info`.
    public var json: [String: Any] {
        var object: [String: Any] = ["host": host, "version": version, "osVersion": osVersion, "channel": channel, "switches": switches]
        if let chip { object["chip"] = chip }
        return object
    }

    /// "Apple M2 Pro" stays, any Intel processor is "Intel", anything else is left out.
    public static func chipFamily(_ brand: String?) -> String? {
        guard let brand = brand?.trimmingCharacters(in: .whitespaces), !brand.isEmpty else { return nil }
        if brand.range(of: "intel", options: .caseInsensitive) != nil { return "Intel" }
        return brand.range(of: #"^Apple( M\d{1,2}( Pro| Max| Ultra)?)?$"#, options: .regularExpression) != nil ? brand : nil
    }

    /// "15.2", or "15.2.1" with a patch version.
    public static func currentOSVersion() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
    }

    /// `machdep.cpu.brand_string` on macOS; nil elsewhere.
    public static func chipBrand() -> String? {
        #if canImport(Darwin)
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
        #else
        return nil
        #endif
    }
}
