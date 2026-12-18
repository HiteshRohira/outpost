import Foundation

/// The App Group the app and its Share Extension share.
/// Read from Info.plist (`AppGroupIdentifier`) so a re-signed build that gets a
/// different group (sideloading tools rewrite `group.` values there) still works.
enum AppGroup {
    static let fallback = "group.com.hiteshrohira.outpost"

    static var identifier: String {
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String)
            .flatMap { $0.hasPrefix("group.") ? $0 : nil } ?? fallback
    }

    /// Defaults for the group, only when the container is really provisioned.
    static var defaults: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil else { return nil }
        return UserDefaults(suiteName: identifier)
    }
}

/// Pulls a chess.com username out of whatever the user typed, pasted or shared:
/// a bare name, `@name`, or a profile / stats / archive link (also inside a
/// longer "Check out my profile …" message).
enum ChessComProfile {
    /// Generic page that opens the chess.com app when it's installed (universal link).
    static let openURL = URL(string: "https://www.chess.com/home")!

    private static let namePattern = "^[A-Za-z0-9][A-Za-z0-9_-]{2,24}$"

    static func isValidName(_ s: String) -> Bool {
        s.range(of: namePattern, options: .regularExpression) != nil
    }

    /// Username from a bare name or a chess.com profile link.
    static func username(from raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let fromLink = username(inLinksOf: text) { return fromLink }
        let bare = text.hasPrefix("@") ? String(text.dropFirst()) : text
        return isValidName(bare) ? bare : nil
    }

    /// Username from a chess.com profile link found anywhere in the text (no bare names).
    static func username(inLinksOf text: String) -> String? {
        for url in chessComURLs(in: text) {
            if let u = username(fromURL: url) { return u }
        }
        return nil
    }

    /// chess.com links in the text that aren't recognisably a profile or a game
    /// (e.g. short share links); worth following redirects to resolve.
    static func unresolvedLinks(in text: String) -> [URL] {
        chessComURLs(in: text).filter { username(fromURL: $0) == nil && !isGameURL($0) }
    }

    static func username(fromURL url: URL) -> String? {
        // Only the main site's paths; other subdomains (short share links) get resolved.
        guard let host = url.host?.lowercased(), ["chess.com", "www.chess.com", "m.chess.com"].contains(host) else { return nil }
        let parts = url.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard let first = parts.first?.lowercased() else { return nil }
        var candidate: String?
        switch first {
        case "member", "members":
            candidate = parts.count >= 2 ? parts[1] : nil
        case "stats":
            // /stats/live/blitz/<name>, /stats/daily/chess/<name>
            candidate = parts.count >= 2 ? parts.last : nil
        case "games":
            // /games/archive/<name>
            if parts.count >= 3, parts[1].lowercased() == "archive" { candidate = parts[2] }
        default:
            candidate = nil
        }
        guard let c = candidate?.removingPercentEncoding ?? candidate, isValidName(c) else { return nil }
        return c
    }

    static func isGameURL(_ url: URL) -> Bool {
        let p = url.path.lowercased()
        return p.contains("/game/") || p.hasPrefix("/game") || p.contains("/analysis") || p.contains("/live/")
    }

    static func isChessCom(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "chess.com" || host.hasSuffix(".chess.com")
    }

    private static func chessComURLs(in text: String) -> [URL] {
        var urls: [URL] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(text.startIndex..., in: text)
            urls = detector.matches(in: text, range: range).compactMap(\.url)
        }
        // "chess.com/member/x" without a scheme.
        if urls.isEmpty, text.lowercased().contains("chess.com/"), !text.contains(" "),
           let u = URL(string: "https://" + text) {
            urls = [u]
        }
        return urls.filter(isChessCom)
    }

    /// Follows redirects of short share links (e.g. link.chess.com/…) to find a profile.
    static func resolve(_ text: String) async -> String? {
        if let u = username(from: text) { return u }
        for url in unresolvedLinks(in: text).prefix(2) {
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("Outpost-iOS/0.1", forHTTPHeaderField: "User-Agent")
            guard let (_, response) = try? await URLSession.shared.data(for: req),
                  let final = response.url else { continue }
            if let u = username(fromURL: final) { return u }
        }
        return nil
    }
}
