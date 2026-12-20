import Foundation

/// A place CleanPeek knows by name, relative to the home folder.
public struct KnownLocation: Equatable, Sendable {
    public let rule: String
    public let category: CleanCategory
    public let title: String
    public let detail: String
    /// Relative to home. The first that exists is used (tools move their caches between versions).
    public let paths: [String]
    public let safety: CleanSafety
    public let method: CleanMethod
    public let selected: Bool
    /// An app whose being open is worth a note (its bundle id).
    public let app: String?

    public init(_ rule: String, _ category: CleanCategory, _ title: String, _ detail: String, _ paths: [String],
                safety: CleanSafety = .safe, method: CleanMethod = .deleteContents, selected: Bool = true, app: String? = nil) {
        self.rule = rule
        self.category = category
        self.title = title
        self.detail = detail
        self.paths = paths
        self.safety = safety
        self.method = method
        self.selected = selected
        self.app = app
    }
}

/// Everything CleanPeek looks for by name. Adding a tool's cache is one line here.
public enum CleanRules {
    static let xcode = "com.apple.dt.Xcode"

    public static let developer: [KnownLocation] = [
        KnownLocation("xcode.derivedData", .developer, "Xcode DerivedData",
                      "Build products and indexes. Xcode rebuilds them; the next build of each project takes longer.",
                      ["Library/Developer/Xcode/DerivedData"], app: xcode),
        KnownLocation("xcode.previews", .developer, "SwiftUI preview data",
                      "Xcode Previews' simulators and builds. Recreated the next time you open a preview.",
                      ["Library/Developer/Xcode/UserData/Previews"], app: xcode),
        KnownLocation("xcode.archives", .developer, "Xcode archives",
                      "Builds you archived for distribution. Keep the ones you may need for crash symbols.",
                      ["Library/Developer/Xcode/Archives"], safety: .review, method: .trash, selected: false),
        KnownLocation("xcode.products", .developer, "Xcode Products",
                      "Copies of built apps Xcode keeps for testing on devices. Rebuilt when needed.",
                      ["Library/Developer/Xcode/Products"]),
        KnownLocation("simulator.caches", .developer, "Simulator caches",
                      "Dyld and runtime caches the Simulator rebuilds on first launch.",
                      ["Library/Developer/CoreSimulator/Caches"]),
        KnownLocation("xcode.cache", .developer, "Xcode cache", "Xcode's own downloads and caches.",
                      ["Library/Caches/com.apple.dt.Xcode"], app: xcode),
        KnownLocation("cache.homebrew", .developer, "Homebrew downloads",
                      "Bottles and source archives Homebrew already installed. It downloads them again if needed.",
                      ["Library/Caches/Homebrew"]),
        KnownLocation("cache.npm", .developer, "npm cache", "Packages npm downloaded. npm fetches them again when needed.",
                      [".npm/_cacache"]),
        KnownLocation("cache.yarn", .developer, "Yarn cache", "Packages Yarn downloaded.", ["Library/Caches/Yarn", ".yarn/berry/cache"]),
        KnownLocation("cache.pnpm", .developer, "pnpm store",
                      "pnpm's package store. Projects keep working; pnpm downloads packages again for new installs.",
                      ["Library/pnpm/store", ".local/share/pnpm/store"], safety: .review, selected: false),
        KnownLocation("cache.bun", .developer, "Bun cache", "Packages Bun downloaded.", [".bun/install/cache"]),
        KnownLocation("cache.deno", .developer, "Deno cache", "Modules Deno downloaded and compiled.", ["Library/Caches/deno"]),
        KnownLocation("cache.pip", .developer, "pip cache", "Python packages pip downloaded.", ["Library/Caches/pip"]),
        KnownLocation("cache.uv", .developer, "uv cache", "Python packages uv downloaded.", [".cache/uv"]),
        KnownLocation("cache.poetry", .developer, "Poetry cache", "Python packages Poetry downloaded.", ["Library/Caches/pypoetry"]),
        KnownLocation("cache.swiftpm", .developer, "Swift Package Manager cache", "Package checkouts SwiftPM downloads again.",
                      ["Library/Caches/org.swift.swiftpm"]),
        KnownLocation("cache.cocoapods", .developer, "CocoaPods cache", "Pods CocoaPods downloads again.", ["Library/Caches/CocoaPods"]),
        KnownLocation("cache.carthage", .developer, "Carthage cache", "Dependencies Carthage downloads again.",
                      ["Library/Caches/org.carthage.CarthageKit"]),
        KnownLocation("cache.gradle", .developer, "Gradle caches", "Dependencies and build caches Gradle downloads again.",
                      [".gradle/caches"]),
        KnownLocation("cache.maven", .developer, "Maven repository", "Libraries Maven downloaded. It fetches them again on the next build.",
                      [".m2/repository"], safety: .review, selected: false),
        KnownLocation("cache.cargo", .developer, "Cargo registry cache", "Crates Cargo downloaded.", [".cargo/registry/cache"]),
        KnownLocation("cache.go", .developer, "Go build cache", "Compiled packages Go rebuilds.", ["Library/Caches/go-build"]),
        KnownLocation("cache.nodegyp", .developer, "node-gyp headers", "Node headers node-gyp downloads again.", ["Library/Caches/node-gyp"]),
        KnownLocation("cache.playwright", .developer, "Playwright browsers",
                      "Browsers Playwright installed for tests. `npx playwright install` brings them back.",
                      ["Library/Caches/ms-playwright"], safety: .review, selected: false),
        KnownLocation("cache.puppeteer", .developer, "Puppeteer browsers", "Browsers Puppeteer downloaded for tests.",
                      [".cache/puppeteer"], safety: .review, selected: false),
        KnownLocation("cache.jetbrains", .developer, "JetBrains caches", "Indexes and caches of JetBrains IDEs. Rebuilt on open.",
                      ["Library/Caches/JetBrains"]),
        KnownLocation("cache.vscode", .developer, "VS Code caches", "Code's cached data and downloaded extension packages.",
                      ["Library/Application Support/Code/CachedData"], app: "com.microsoft.VSCode"),
        KnownLocation("cache.vscodeExtensions", .developer, "VS Code extension downloads", "Extension installers Code already used.",
                      ["Library/Application Support/Code/CachedExtensionVSIXs"]),
        KnownLocation("cache.huggingface", .developer, "Hugging Face cache",
                      "Models and datasets downloaded by Hugging Face libraries. Large, and downloaded again the next time a script needs them.",
                      [".cache/huggingface/hub"], safety: .review, method: .delete, selected: false),
    ]

    /// Device support files: one folder per OS version, copied from devices.
    public static let deviceSupportFolders = ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport"]

    /// Caches never listed: system services that store state in Caches, and folders macOS protects anyway.
    public static let protectedCaches: Set<String> = Set([
        "CloudKit", "com.apple.bird", "com.apple.akd", "com.apple.ap.adprivacyd", "com.apple.nsurlsessiond",
        "com.apple.containermanagerd", "com.apple.HomeKit", "FamilyCircle", "com.apple.iCloudHelper", "com.apple.homed",
        "com.apple.findmy.fmipcore", "com.apple.amsengagementd", "com.apple.AppleMediaServices", "com.apple.passd",
        "com.apple.Safari.SafeBrowsing", "com.apple.cloudd", "com.apple.parsecd", "GeoServices", "com.apple.commerce",
        "com.apple.appstoreagent", "com.apple.icloud.fmfd", "com.apple.tiswitcher.cache", "com.apple.nbagent",
        "app.macpeek.MacPeek", "app.macpeek.agent",
    ]).union(privacyCaches)

    /// Caches of Apple apps that hold personal data. macOS asks for permission (music library, photos, mail, messages,
    /// contacts…) when another program opens them; on a Mac running the agent nobody is there to answer and the scan
    /// would wait for ever. They are never opened, with or without Full Disk Access.
    public static let privacyCaches: Set<String> = [
        "com.apple.Music", "com.apple.iTunes", "com.apple.AMPLibraryAgent", "com.apple.AMPArtworkAgent",
        "com.apple.AMPDeviceDiscoveryAgent", "com.apple.amp.mediasharingd", "com.apple.TV", "com.apple.podcasts",
        "com.apple.Podcasts", "com.apple.Photos", "com.apple.photoanalysisd", "com.apple.photolibraryd",
        "com.apple.mediaanalysisd", "com.apple.mail", "com.apple.MailServiceAgent", "com.apple.Messages",
        "com.apple.imagent", "com.apple.Safari", "com.apple.AddressBook", "com.apple.contacts", "com.apple.iCal",
        "com.apple.CalendarAgent", "com.apple.reminders", "com.apple.remindd", "com.apple.Notes", "com.apple.notes",
        "com.apple.Home", "com.apple.findmy", "com.apple.FaceTime", "com.apple.Journal", "com.apple.VoiceMemos",
        "com.apple.voicememod", "com.apple.mobileslideshow",
    ]

    /// Home folders macOS guards with its own permission prompt (Files and Folders). Without Full Disk Access the scan
    /// never opens them, so it never sets off a prompt; with it, they are read like any other folder.
    public static let guardedHomeFolders: Set<String> = ["Desktop", "Documents", "Downloads"]

    /// Library folders searched for files of apps that are gone (named by bundle identifier).
    public static let leftoverFolders = ["Library/Application Support", "Library/Preferences", "Library/Saved Application State",
                                         "Library/HTTPStorages", "Library/WebKit"]

    /// Installer files left in Downloads.
    public static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]

    /// Folders the home walk never enters: CleanPeek covers them by name, or they hold libraries apps manage.
    public static let skippedHomeFolders: Set<String> = ["Library", ".Trash", "Applications", ".Spotlight-V100", ".fseventsd"]
    public static let skippedPackageExtensions: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary",
                                                               "fcpbundle", "logicx", "band", "xcarchive", "lrlibrary", "aplibrary",
                                                               "sparsebundle", "bundle", "framework"]

    /// A reverse-DNS name, e.g. `com.example.App` (at least three parts, letters first).
    public static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        guard parts.count >= 3, let first = parts.first, first.count >= 2, first.count <= 8,
              first.allSatisfy({ $0.isLetter }) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
    }

    /// Bundle id of a leftover file's name: `com.x.App.plist` → `com.x.App`, `com.x.App.savedState` → `com.x.App`.
    public static func bundleID(fromLibraryName name: String) -> String? {
        var base = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        return looksLikeBundleID(base) ? base : nil
    }

    /// Apple's own and system names are never leftovers.
    public static func isSystemBundleID(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("app.macpeek.")
            || lower.hasPrefix("systemgroup.")
    }
}
