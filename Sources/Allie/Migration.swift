import Foundation

/// Moves preferences and shelf files from Allie's earlier app identities without overwriting newer
/// files. The old copies remain in place as a recovery path.
enum Migration {
    private static let legacyDomains = [
        "io.github.vendavalsc.allie",
        "io.github.vendavalsc.shima",
        "local.isle"
    ]
    private static let legacyFolders = ["Shima", "Isle"]
    private static let doneKey = "com.allie.app.migration.completed"

    static func toAllie() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }

        for domain in legacyDomains {
            guard let old = defaults.persistentDomain(forName: domain) else { continue }
            for (key, value) in old where defaults.object(forKey: key) == nil && !key.hasPrefix("debug") {
                defaults.set(value, forKey: key)
            }
        }

        do {
            try mergeLegacyFolders()
            defaults.set(true, forKey: doneKey)
        } catch {
            // Retrying on the next launch is safe: preference copies are additive and file copies
            // never replace an existing Allie file.
            NSLog("Allie: could not finish moving legacy data: %@", error.localizedDescription)
        }
    }

    private static func mergeLegacyFolders() throws {
        let fileManager = FileManager.default
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        let destination = support.appendingPathComponent("Allie", isDirectory: true)
        for name in legacyFolders {
            let source = support.appendingPathComponent(name, isDirectory: true)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try mergeDirectoryContents(from: source, into: destination)
        }
    }

    private static func mergeDirectoryContents(from source: URL, into destination: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let children = try fileManager.contentsOfDirectory(at: source,
                                                           includingPropertiesForKeys: [.isDirectoryKey],
                                                           options: [])
        for child in children {
            let target = destination.appendingPathComponent(child.lastPathComponent)
            let sourceIsDirectory = try child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            if fileManager.fileExists(atPath: target.path) {
                let targetIsDirectory = try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                if sourceIsDirectory && targetIsDirectory {
                    try mergeDirectoryContents(from: child, into: target)
                }
                continue
            }
            try fileManager.copyItem(at: child, to: target)
        }
    }
}
