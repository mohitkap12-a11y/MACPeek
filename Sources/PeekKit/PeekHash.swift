import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// SHA-256 fingerprints. Gallery packages are pinned by the hash of their unpacked folder; an installed peek's folder is
/// fingerprinted so MacPeek notices when its files change after approval.
public enum PeekHash {
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(fileAt url: URL) throws -> String {
        sha256(try Data(contentsOf: url))
    }

    /// Hash of every regular file under `folder` (relative path, size and bytes, in path order). Stable across copies.
    public static func sha256(folder: URL) throws -> String {
        var hasher = SHA256()
        for relative in try files(in: folder) {
            let data = try Data(contentsOf: folder.appendingPathComponent(relative))
            hasher.update(data: Data("\(relative)\u{0}\(data.count)\u{0}".utf8))
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Relative paths of the regular files under `folder`, sorted. Hidden files and `.build` are skipped.
    static func files(in folder: URL) throws -> [String] {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        guard let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: base),
                                                              includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                                                              options: [.skipsHiddenFiles]) else { return [] }
        var paths: [String] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if values.isDirectory == true, url.lastPathComponent == ".build" { enumerator.skipDescendants(); continue }
            guard values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(base + "/") else { continue }
            paths.append(String(path.dropFirst(base.count + 1)))
        }
        return paths.sorted()
    }
}
