import Foundation

/// Raw game from the chess.com monthly archive endpoint.
struct ChessComGame: Decodable, Hashable {
    struct Side: Decodable, Hashable {
        var username: String
        var rating: Int?
        var result: String?
    }
    var url: String
    var pgn: String?
    var end_time: Int?
    var time_class: String?
    var rules: String?
    var uuid: String?
    var white: Side
    var black: Side

    var gameId: String { ChessComLinks.gameId(in: url) ?? url }

    /// True when `id` (numeric id or UUID from a link) names this game.
    func matches(_ id: String) -> Bool { gameId == id || uuid?.lowercased() == id.lowercased() }
}

private struct ArchivesResponse: Decodable { var archives: [String] }
private struct MonthResponse: Decodable { var games: [ChessComGame] }

enum ChessComError: LocalizedError, Equatable {
    case noSuchPlayer(String)
    case network
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .noSuchPlayer(let u): "No chess.com player named \(u)."
        case .network: "Couldn't reach chess.com."
        case .rateLimited: "chess.com is busy. Try again in a minute."
        }
    }
}

/// Minimal chess.com public API client with ETag support.
/// Requests carry only a generic User-Agent, never personal data.
/// MainActor-owned so ETags are never mutated concurrently.
@MainActor
final class ChessComClient {
    private enum Fetch { case notModified, notFound, data(Data) }

    static let userAgent = "Outpost-iOS/0.1"

    private let session: URLSession

    /// ETag per URL. Persisted by the caller.
    var etags: [String: String] = [:]

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 20
        cfg.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept": "application/json"]
        session = URLSession(configuration: cfg)
    }

    private func get(_ urlString: String, useETag: Bool = true) async throws -> Fetch {
        guard let url = URL(string: urlString) else { throw ChessComError.network }
        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if useETag, let tag = etags[urlString] { req.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) } catch { throw ChessComError.network }
        guard let http = response as? HTTPURLResponse else { throw ChessComError.network }
        switch http.statusCode {
        case 304: return .notModified
        case 200:
            if let tag = http.value(forHTTPHeaderField: "ETag") { etags[urlString] = tag }
            return .data(data)
        case 404, 410: return .notFound
        case 429: throw ChessComError.rateLimited
        default: throw ChessComError.network
        }
    }

    /// chess.com usernames are letters, digits, "_" and "-"; encode anything else (incl. "/").
    nonisolated static func archivesURL(_ user: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        let u = user.lowercased().addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return "https://api.chess.com/pub/player/\(u)/games/archives"
    }

    /// Monthly archive URLs, oldest first. nil = unchanged since last call.
    func archives(user: String) async throws -> [String]? {
        switch try await get(Self.archivesURL(user)) {
        case .notModified: return nil
        case .notFound: throw ChessComError.noSuchPlayer(user)
        case .data(let data):
            guard let r = try? JSONDecoder().decode(ArchivesResponse.self, from: data) else { throw ChessComError.network }
            return r.archives
        }
    }

    /// Games in a monthly archive (standard chess only). nil = unchanged.
    func games(archive url: String, useETag: Bool = true) async throws -> [ChessComGame]? {
        switch try await get(url, useETag: useETag) {
        case .notModified: return nil
        case .notFound: return [] // an empty or missing month
        case .data(let data):
            // Months can be large; decode off the main thread.
            return try await Task.detached(priority: .utility) { try Self.decodeMonth(data) }.value
        }
    }

    nonisolated static func decodeMonth(_ data: Data) throws -> [ChessComGame] {
        do {
            return try JSONDecoder().decode(MonthResponse.self, from: data).games
                .filter { ($0.rules ?? "chess") == "chess" && ($0.pgn?.isEmpty == false) }
        } catch {
            throw ChessComError.network
        }
    }
}

enum ChessComLinks {
    /// Extracts the game id (numeric, or a UUID in newer links) from chess.com links such as
    /// `chess.com/game/live/<id>`, `/game/daily/<id>`, `/game/<id>`, `/live/game/<id>`.
    static func gameId(in text: String) -> String? {
        let id = #"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}|\d{3,})"#
        let pattern = #"chess\.com/(?:[a-z]{2}/)?(?:analysis/)?(?:game/(?:live/|daily/|computer/)?|live/game/|daily/game/|live#g=|game/live#g=)"# + id
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    static func isChessComLink(_ text: String) -> Bool {
        text.range(of: "chess.com", options: .caseInsensitive) != nil && gameId(in: text) != nil
    }
}
