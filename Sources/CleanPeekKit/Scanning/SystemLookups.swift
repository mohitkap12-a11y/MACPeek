import Foundation
#if canImport(CoreServices)
import CoreServices
#endif

/// When macOS last saw an app or file opened. Spotlight keeps this (`kMDItemLastUsedDate`); where it has nothing (the
/// file was never opened since Spotlight indexed it, or indexing is off) the answer is nil, never a guess.
public enum SpotlightDates {
    public static let lastUsed: @Sendable (String) -> Date? = { path in
        #if canImport(CoreServices) && os(macOS)
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
              let value = MDItemCopyAttribute(item, kMDItemLastUsedDate) else { return nil }
        return value as? Date
        #else
        return nil
        #endif
    }
}

/// Whether macOS knows an app with a bundle identifier anywhere (Launch Services), so the files of an app that lives
/// outside /Applications are never called leftovers.
public enum InstalledApps {
    public static let isInstalled: @Sendable (String) -> Bool = { bundleID in
        #if canImport(CoreServices) && os(macOS)
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL] else {
            return false
        }
        return urls.contains { !$0.path.contains("/.Trash/") }
        #else
        return true
        #endif
    }
}

/// Bundle identifiers of apps that are running, read from the process list so it works for the headless agent too.
public enum RunningApps {
    /// `ps -axo comm=` lists executables; those inside an `.app` give its bundle.
    public static func bundleIDs(fromProcessList output: String) -> Set<String> {
        var ids = Set<String>()
        var seen = Set<String>()
        for line in output.split(separator: "\n") {
            let path = String(line).trimmingCharacters(in: .whitespaces)
            guard let range = path.range(of: ".app/Contents/MacOS/") else { continue }
            let bundle = String(path[..<range.lowerBound]) + ".app"
            guard seen.insert(bundle).inserted, let id = AppBundle.bundleID(at: bundle) else { continue }
            ids.insert(id)
        }
        return ids
    }
}

/// Reads an app bundle's Info.plist without AppKit.
public enum AppBundle {
    public static func info(at bundlePath: String) -> [String: Any]? {
        let plist = (bundlePath as NSString).appendingPathComponent("Contents/Info.plist")
        guard let data = FileManager.default.contents(atPath: plist),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return object
    }

    public static func bundleID(at bundlePath: String) -> String? { info(at: bundlePath)?["CFBundleIdentifier"] as? String }

    public static func name(at bundlePath: String) -> String {
        let info = info(at: bundlePath)
        return (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
            ?? ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
