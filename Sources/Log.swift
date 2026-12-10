import Foundation

/// Tiny append-only log in ~/Library/Logs/Thrum.log (echoed to stdout in CLI mode).
enum Log {
    static var echo = false
    /// Off in the self-test: it runs next to the real app and must not write into its log.
    static var toFile = true
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Thrum.log")
    }()
    private static let queue = DispatchQueue(label: "log", qos: .utility)
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        if echo { FileHandle.standardOutput.write(line.data(using: .utf8)!) }
        guard toFile else { return }
        queue.async {
            // Keep the log small: start over past 2 MB.
            if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 2_000_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8)!)
                try? handle.close()
            } else {
                try? line.data(using: .utf8)!.write(to: url)
            }
        }
    }

    static func flush() { queue.sync {} }
}
