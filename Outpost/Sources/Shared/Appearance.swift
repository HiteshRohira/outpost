import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO

extension UTType {
    /// A `.chesspack` file: JSON holding piece sets and/or board themes (see tools/make_pack.py).
    static let chessPack = UTType(exportedAs: "com.hiteshrohira.outpost.pack", conformingTo: .data)
}

// MARK: - Models

struct BoardTheme: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var light: String
    var dark: String
    var lastMoveLight: String?
    var lastMoveDark: String?

    var lightColor: Color { Color(hex: light) ?? .white }
    var darkColor: Color { Color(hex: dark) ?? .gray }
    /// Last-move tint; a warm yellow wash when the theme doesn't set one.
    func lastMoveColor(light isLight: Bool) -> Color {
        if let hex = isLight ? lastMoveLight : lastMoveDark, let c = Color(hex: hex) { return c.opacity(0.75) }
        return Color(red: 1.0, green: 0.93, blue: 0.30).opacity(isLight ? 0.42 : 0.38)
    }

    var isValid: Bool { Color(hex: light) != nil && Color(hex: dark) != nil && !id.isEmpty && !name.isEmpty }

    static let builtIns: [BoardTheme] = [
        BoardTheme(id: "studio", name: "Studio", light: "#E5E8EC", dark: "#7D8E9E", lastMoveLight: "#A6CBEA", lastMoveDark: "#5F96C6"),
        BoardTheme(id: "paper", name: "Notebook", light: "#EFE6D2", dark: "#C2A97E", lastMoveLight: "#E8D48B", lastMoveDark: "#CFAE4E"),
        BoardTheme(id: "green", name: "Green", light: "#EEEED2", dark: "#769656", lastMoveLight: "#F6F669", lastMoveDark: "#BACA44"),
        BoardTheme(id: "walnut", name: "Walnut", light: "#F0D9B5", dark: "#B58863", lastMoveLight: "#F6EB72", lastMoveDark: "#DCC34B"),
        BoardTheme(id: "ocean", name: "Ocean", light: "#DEE3E6", dark: "#8CA2AD", lastMoveLight: "#C3D887", lastMoveDark: "#92B166"),
        BoardTheme(id: "slate", name: "Slate", light: "#E6E8EB", dark: "#A3ABB5", lastMoveLight: "#F2EB8D", lastMoveDark: "#C9C26A"),
        BoardTheme(id: "lavender", name: "Lavender", light: "#ECE8F4", dark: "#9D8FC4", lastMoveLight: "#F3E98A", lastMoveDark: "#C2B86C"),
        BoardTheme(id: "coral", name: "Coral", light: "#F6E8DE", dark: "#D58C6E", lastMoveLight: "#F7EA85", lastMoveDark: "#E2C25A"),
        BoardTheme(id: "night", name: "Night", light: "#C5CDD8", dark: "#6E7E93", lastMoveLight: "#D9D98A", lastMoveDark: "#A3A85E"),
    ]
}

struct PieceSetInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let builtIn: Bool
}

/// On-disk pack format. Unknown keys (e.g. "svg") are ignored.
struct PackFile: Codable {
    var format: String
    var version: Int
    var name: String?
    var pieceSets: [PackPieceSet]?
    var boardThemes: [BoardTheme]?
}

struct PackPieceSet: Codable {
    var id: String
    var name: String
    var revision: Int?
    var images: [String: String]
}

struct PackImportResult: Identifiable, Equatable {
    let id = UUID()
    var pieceSetIds: [String]
    var boardThemeIds: [String]
    var title: String
    /// What was in use before the pack was applied, for "Switch back".
    var previousPieceSet: String?
    var previousBoard: String?

    /// False when the pack only updated what was already in use, so there's nothing to go back to.
    var canSwitchBack: Bool {
        let newPieces = pieceSetIds.first.map { $0 != previousPieceSet } ?? false
        let newBoard = boardThemeIds.first.map { $0 != previousBoard } ?? false
        return newPieces || newBoard
    }
}

enum PackError: LocalizedError {
    case unreadable, tooLarge, notAPack, newerVersion, empty, badPieceSet(String), badBoard(String)
    var errorDescription: String? {
        switch self {
        case .unreadable: "That file couldn't be opened."
        case .tooLarge: "That file is too large to be a pack."
        case .notAPack: "That isn't an Outpost pack."
        case .newerVersion: "This pack needs a newer version of the app."
        case .empty: "This pack has no pieces or boards in it."
        case .badPieceSet(let n): "The piece set “\(n)” is missing some pieces."
        case .badBoard(let n): "The board “\(n)” has invalid colours."
        }
    }
}

// MARK: - Store

/// A pack that has been read and checked off the main thread, with ids already namespaced.
struct ValidatedPack {
    var title: String
    var pieceSets: [PackPieceSet]
    var boardThemes: [BoardTheme]
}

/// The chosen piece set and board theme, the 10 built-in sets, and anything imported from packs.
@MainActor
final class Appearance: ObservableObject {
    static let shared = Appearance()
    static let defaultPieceSet = "03-classic-line"
    nonisolated static let codes = ["wK", "wQ", "wR", "wB", "wN", "wP", "bK", "bQ", "bR", "bB", "bN", "bP"]
    nonisolated static let maxPackBytes = 20 * 1024 * 1024
    nonisolated static let maxPieceSetsPerPack = 20
    nonisolated static let maxBoardsPerPack = 50
    /// Piece images must be between 32 and 1024 px on each side.
    nonisolated static let pixelRange = 32...1024

    @Published private(set) var pieceSets: [PieceSetInfo] = []
    @Published private(set) var importedBoards: [BoardTheme] = []
    @Published var pieceSetId: String { didSet { if pieceSetId != oldValue { defaults.set(pieceSetId, forKey: Keys.pieces) } } }
    @Published var boardThemeId: String { didSet { if boardThemeId != oldValue { defaults.set(boardThemeId, forKey: Keys.board) } } }

    private enum Keys { static let pieces = "appearance.pieceSet", board = "appearance.boardTheme", notebook = "appearance.notebook", studio = "appearance.studio" }
    private let defaults = UserDefaults.standard
    /// Base64 PNGs per set, kept until first use; decoded images are cached.
    private var encoded: [String: [String: String]] = [:]
    private var cache: [String: [String: UIImage]] = [:]
    private var builtInSets: [PieceSetInfo] = []

    var boardThemes: [BoardTheme] { BoardTheme.builtIns + importedBoards }
    var board: BoardTheme { boardThemes.first { $0.id == boardThemeId } ?? BoardTheme.builtIns[0] }

    private init() {
        // Once, when the studio look arrives: a board that was the default before gives way to the new one.
        // Green picked after the notebook look came was a choice, so it stays.
        if !defaults.bool(forKey: Keys.studio) {
            defaults.set(true, forKey: Keys.studio)
            let old = defaults.bool(forKey: Keys.notebook) ? ["paper"] : ["paper", "green"]
            if let board = defaults.string(forKey: Keys.board), old.contains(board) { defaults.removeObject(forKey: Keys.board) }
        }
        pieceSetId = defaults.string(forKey: Keys.pieces) ?? Self.defaultPieceSet
        boardThemeId = defaults.string(forKey: Keys.board) ?? BoardTheme.builtIns[0].id
        loadBuiltIns()
        reloadImported()
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trimCache() }
        }
    }

    // MARK: Images

    /// The current set's image for a code like "wK"; falls back to the bundled asset.
    func image(_ code: String) -> Image {
        if let ui = uiImage(code, set: pieceSetId) { return Image(uiImage: ui) }
        return Image(code)
    }

    func image(_ code: String, set: String) -> Image {
        if let ui = uiImage(code, set: set) { return Image(uiImage: ui) }
        return Image(code)
    }

    func uiImage(_ code: String, set: String) -> UIImage? {
        if let img = cache[set]?[code] { return img }
        guard let b64 = encoded[set]?[code], let data = Data(base64Encoded: b64),
              let img = UIImage(data: data, scale: 1) else { return nil }
        cache[set, default: [:]][code] = img
        return img
    }

    /// Drops decoded images for every set except the one in use (memory warnings, leaving the picker).
    func trimCache() {
        cache = cache.filter { $0.key == pieceSetId }
    }

    // MARK: Loading

    private nonisolated static var packsDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Packs", isDirectory: true)
    }
    private nonisolated static var piecesDir: URL { packsDir.appendingPathComponent("pieces", isDirectory: true) }
    private nonisolated static var boardsFile: URL { packsDir.appendingPathComponent("boards.json") }

    /// The 10 bundled sets. Read once; they never change while the app runs.
    private func loadBuiltIns() {
        let bundled = (Bundle.main.urls(forResourcesWithExtension: "chesspack", subdirectory: nil) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in bundled {
            guard let pack = try? Self.decode(Data(contentsOf: url)) else { continue }
            for ps in pack.pieceSets ?? [] where Self.hasAllPieces(ps) && encoded[ps.id] == nil {
                encoded[ps.id] = ps.images
                builtInSets.append(PieceSetInfo(id: ps.id, name: ps.name, builtIn: true))
            }
        }
    }

    /// Imported sets and boards from Application Support. These were fully checked when imported.
    func reloadImported() {
        for id in encoded.keys where id.hasPrefix("user.") { encoded[id] = nil; cache[id] = nil }
        var sets = builtInSets
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.piecesDir, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let dated = files.filter { $0.pathExtension == "json" }.map { url in
            (url, (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }.sorted { $0.1 < $1.1 }
        for (url, _) in dated {
            guard let ps = try? JSONDecoder().decode(PackPieceSet.self, from: Data(contentsOf: url)),
                  ps.id.hasPrefix("user."), Self.hasAllPieces(ps),
                  !sets.contains(where: { $0.id == ps.id }) else { continue }
            encoded[ps.id] = ps.images
            sets.append(PieceSetInfo(id: ps.id, name: ps.name, builtIn: false))
        }
        pieceSets = sets
        var boards: [BoardTheme] = []
        for b in (try? JSONDecoder().decode([BoardTheme].self, from: Data(contentsOf: Self.boardsFile))) ?? []
        where b.isValid && b.id.hasPrefix("user.") && !boards.contains(where: { $0.id == b.id }) {
            boards.append(b)
        }
        importedBoards = boards
        fixSelection()
    }

    private func fixSelection() {
        if !pieceSets.contains(where: { $0.id == pieceSetId }) { pieceSetId = pieceSets.first?.id ?? Self.defaultPieceSet }
        if !boardThemes.contains(where: { $0.id == boardThemeId }) { boardThemeId = BoardTheme.builtIns[0].id }
    }

    private nonisolated static func decode(_ data: Data) throws -> PackFile {
        guard let pack = try? JSONDecoder().decode(PackFile.self, from: data),
              pack.format == "outpost-pack" || pack.format == "chesstutor-pack",
              pack.version >= 1 else {
            throw PackError.notAPack
        }
        guard pack.version == 1 else { throw PackError.newerVersion }
        return pack
    }

    private nonisolated static func hasAllPieces(_ ps: PackPieceSet) -> Bool {
        codes.allSatisfy { !(ps.images[$0] ?? "").isEmpty }
    }

    /// Every piece is a single real image within `pixelRange`. Sizes are read from the header
    /// first, so a tiny file claiming a huge bitmap is rejected before anything is decoded.
    private nonisolated static func imagesAreValid(_ ps: PackPieceSet) -> Bool {
        codes.allSatisfy { code in
            guard let b64 = ps.images[code], let data = Data(base64Encoded: b64),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(src) == 1,
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int,
                  let h = props[kCGImagePropertyPixelHeight] as? Int,
                  pixelRange.contains(w), pixelRange.contains(h) else { return false }
            return CGImageSourceCreateImageAtIndex(src, 0, nil) != nil
        }
    }

    // MARK: Import / delete

    /// Opens a pack from AirDrop, Files or the in-app importer, then shows a preview sheet or an alert
    /// on top of whatever is on screen. `fromSystem` is true for files iOS handed over via `onOpenURL`.
    func handleIncoming(_ url: URL, fromSystem: Bool) {
        Task {
            let checked = await Task.detached(priority: .userInitiated) {
                Result { try Self.readAndValidate(url) }
            }.value
            // Files iOS hands over are copied into our Documents/Inbox; don't let them pile up.
            if fromSystem, Self.isInOwnInbox(url) { try? FileManager.default.removeItem(at: url) }
            do {
                var result = try store(checked.get())
                result.previousPieceSet = pieceSetId
                result.previousBoard = boardThemeId
                apply(result)     // someone sent this pack on purpose: use it right away, with an easy way back
                Haptics.success()
                PackPresenter.showImported(result)
            } catch {
                showError(error)
            }
        }
    }

    func showError(_ error: Error) {
        Haptics.failure()
        let message = (error as? LocalizedError)?.errorDescription ?? PackError.unreadable.errorDescription ?? ""
        PackPresenter.showError(message)
    }

    private nonisolated static func isInOwnInbox(_ url: URL) -> Bool {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path + "/"
        return url.resolvingSymlinksInPath().path.hasPrefix(inbox)
    }

    /// Reads at most `maxPackBytes + 1` bytes, coordinating with iCloud Drive / file providers.
    private nonisolated static func readBounded(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordError: NSError?
        var result: Result<Data, Error> = .failure(PackError.unreadable)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordError) { u in
            do {
                let handle = try FileHandle(forReadingFrom: u)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: maxPackBytes + 1) ?? Data()
                result = data.count > maxPackBytes ? .failure(PackError.tooLarge) : .success(data)
            } catch {
                result = .failure(PackError.unreadable)
            }
        }
        if coordError != nil { throw PackError.unreadable }
        return try result.get()
    }

    /// Everything that can be done without touching app state: read, decode, check, normalise ids.
    nonisolated static func readAndValidate(_ url: URL) throws -> ValidatedPack {
        let pack = try decode(readBounded(url))
        let rawSets = pack.pieceSets ?? [], rawBoards = pack.boardThemes ?? []
        guard !rawSets.isEmpty || !rawBoards.isEmpty else { throw PackError.empty }
        guard rawSets.count <= maxPieceSetsPerPack, rawBoards.count <= maxBoardsPerPack else { throw PackError.tooLarge }

        // Imported ids live in their own namespace, so a pack can never replace a built-in.
        // Re-importing the same id replaces the earlier copy (that's how updates arrive).
        var sets: [PackPieceSet] = []
        for var ps in rawSets {
            ps.name = ps.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ps.name.isEmpty, let s = slug(ps.id) ?? slug(ps.name) else { throw PackError.badPieceSet(ps.name.isEmpty ? "Untitled" : ps.name) }
            ps.id = "user." + s
            ps.images = ps.images.filter { codes.contains($0.key) }
            guard hasAllPieces(ps), imagesAreValid(ps) else { throw PackError.badPieceSet(ps.name) }
            sets.removeAll { $0.id == ps.id }
            sets.append(ps)
        }
        var boards: [BoardTheme] = []
        for var b in rawBoards {
            b.name = b.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !b.name.isEmpty, let s = slug(b.id) ?? slug(b.name) else { throw PackError.badBoard(b.name.isEmpty ? "Untitled" : b.name) }
            b.id = "user." + s
            guard b.isValid else { throw PackError.badBoard(b.name) }
            boards.removeAll { $0.id == b.id }
            boards.append(b)
        }
        let packName = pack.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = !packName.isEmpty ? packName : (sets.first?.name ?? boards.first?.name ?? "Pack")
        return ValidatedPack(title: title, pieceSets: sets, boardThemes: boards)
    }

    /// Writes a checked pack. Everything is encoded and staged as temp files first, so a failure
    /// part-way leaves the existing packs untouched.
    func store(_ pack: ValidatedPack) throws -> PackImportResult {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.piecesDir, withIntermediateDirectories: true)
        var staged: [(tmp: URL, dest: URL)] = []
        do {
            for ps in pack.pieceSets {
                let dest = Self.piecesDir.appendingPathComponent(ps.id + ".json")
                let tmp = Self.piecesDir.appendingPathComponent(ps.id + ".json.tmp")
                try JSONEncoder().encode(ps).write(to: tmp, options: .atomic)
                staged.append((tmp, dest))
            }
            if !pack.boardThemes.isEmpty {
                var all = importedBoards
                for b in pack.boardThemes {
                    all.removeAll { $0.id == b.id }
                    all.append(b)
                }
                let tmp = Self.packsDir.appendingPathComponent("boards.json.tmp")
                try JSONEncoder().encode(all).write(to: tmp, options: .atomic)
                staged.append((tmp, Self.boardsFile))
            }
        } catch {
            for s in staged { try? fm.removeItem(at: s.tmp) }
            throw PackError.unreadable
        }
        for s in staged {
            if fm.fileExists(atPath: s.dest.path) {
                _ = try? fm.replaceItemAt(s.dest, withItemAt: s.tmp)
            } else {
                try? fm.moveItem(at: s.tmp, to: s.dest)
            }
        }
        reloadImported()
        return PackImportResult(pieceSetIds: pack.pieceSets.map(\.id), boardThemeIds: pack.boardThemes.map(\.id), title: pack.title)
    }

    func apply(_ result: PackImportResult) {
        if let s = result.pieceSetIds.first { pieceSetId = s }
        if let b = result.boardThemeIds.first { boardThemeId = b }
    }

    func revert(_ result: PackImportResult) {
        if let s = result.previousPieceSet, pieceSets.contains(where: { $0.id == s }) { pieceSetId = s }
        if let b = result.previousBoard, boardThemes.contains(where: { $0.id == b }) { boardThemeId = b }
    }

    func deletePieceSet(_ id: String) {
        guard pieceSets.contains(where: { $0.id == id && !$0.builtIn }) else { return }
        try? FileManager.default.removeItem(at: Self.piecesDir.appendingPathComponent(id + ".json"))
        reloadImported()
    }

    func deleteBoard(_ id: String) {
        guard importedBoards.contains(where: { $0.id == id }) else { return }
        let rest = importedBoards.filter { $0.id != id }
        try? JSONEncoder().encode(rest).write(to: Self.boardsFile, options: .atomic)
        importedBoards = rest
        fixSelection()
    }

    /// Lowercase letters, digits and dashes; nil when nothing usable is left.
    private nonisolated static func slug(_ s: String) -> String? {
        let cleaned = s.lowercased().map { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" ? $0 : "-" }
        let out = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return out.isEmpty ? nil : String(out.prefix(60))
    }
}

/// Presents pack results on top of whatever is showing (tabs, sheets, full-screen lessons), waiting
/// for any presentation that is still animating, so the sheet or alert is never silently dropped.
@MainActor
enum PackPresenter {
    static func showImported(_ result: PackImportResult) {
        let host = UIHostingController<PackImportedSheet?>(rootView: nil)
        host.rootView = PackImportedSheet(result: result) { [weak host] in host?.dismiss(animated: true) }
        host.view.backgroundColor = .systemBackground
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.custom { ctx in min(640, ctx.maximumDetentValue) }, .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host)
    }

    static func showError(_ message: String) {
        let alert = UIAlertController(title: "Couldn't add pack", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert)
    }

    private static func present(_ vc: UIViewController, attempt: Int = 0) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let busy = top.presentedViewController != nil || top.isBeingPresented || top.isBeingDismissed
            || top.transitionCoordinator != nil
        if busy && attempt < 30 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { present(vc, attempt: attempt + 1) }
            return
        }
        top.present(vc, animated: true)
    }
}

extension Color {
    /// "#RRGGBB" or "RRGGBB".
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
