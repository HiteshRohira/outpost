import Foundation

/// Reading a saved file without ever losing it.
enum SavedFile {
    enum Outcome<T> {
        case loaded(T)
        case missing
        /// The contents made no sense. A copy was kept, so starting over is safe.
        case setAside(URL)
        /// The file is there but can't be opened right now. Don't write over it.
        case unavailable
    }

    static func read<T: Decodable>(_ type: T.Type, at url: URL) -> Outcome<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else {
            Log.storage.error("\(url.lastPathComponent, privacy: .public) can't be opened; not saving over it")
            return .unavailable
        }
        if let value = try? JSONDecoder().decode(type, from: data) { return .loaded(value) }
        // A new name each time, so a second bad file doesn't replace the first copy.
        let name = url.deletingPathExtension().lastPathComponent
        let copy = url.deletingLastPathComponent()
            .appendingPathComponent("\(name).unreadable-\(Int(Date().timeIntervalSince1970 * 1000)).json")
        do { try data.write(to: copy, options: .atomic) } catch { return .unavailable }
        Log.storage.error("\(url.lastPathComponent, privacy: .public) couldn't be read; kept a copy as \(copy.lastPathComponent, privacy: .public)")
        return .setAside(copy)
    }
}
