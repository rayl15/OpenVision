// OpenVision - WebSearchService.swift
// Web search cascade: Tavily (when a key is set), then Keenable (only when turned on in
// Settings → Web Search), then free DuckDuckGo with no API key.
//
// DuckDuckGo is two-stage: (1) the Instant Answer API for clean facts/definitions/calculations, then
// (2) the real search endpoint (html.duckduckgo.com) parsed for result snippets, which DOES
// carry live/current results (news, scores, etc.). The caller (Gemma) summarizes the snippets.
//
// Note: stage 2 parses HTML from an unofficial endpoint, so it can rate-limit or change format.
// It's the same approach most "free DuckDuckGo" integrations use.

import Foundation

enum WebSearchService {

    /// Returns a text blob of search findings for `query`, or "" if nothing was found.
    static func search(_ query: String) async -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // 1) Tavily (if configured) — real live content, built for LLMs. Best for news/prices/scores.
        if let tavily = await tavilySearch(trimmed), !tavily.isEmpty {
            return tavily
        }
        // 2) Keenable — only if the user turned it on. Off by default, since it sends the
        //    query to another third party. Works without a key; a key is optional.
        if let keenable = await keenableSearch(trimmed), !keenable.isEmpty {
            return keenable
        }
        // 3) DuckDuckGo Instant Answer — clean facts / definitions / math (no key).
        if let instant = await instantAnswer(trimmed), !instant.isEmpty {
            return instant
        }
        // 4) DuckDuckGo HTML result snippets (no key; weak for live data).
        return await htmlResults(trimmed)
    }

    // MARK: - Tavily (primary when a key is set)

    private static func tavilySearch(_ query: String) async -> String? {
        let key = await MainActor.run { SettingsManager.shared.settings.tavilyAPIKey.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !key.isEmpty, let url = URL(string: "https://api.tavily.com/search") else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 12
        let body: [String: Any] = [
            "api_key": key,
            "query": query,
            "search_depth": "basic",
            "max_results": 5,
            "include_answer": true
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                NSLog("[OV] Tavily unavailable (HTTP %d)", (response as? HTTPURLResponse)?.statusCode ?? 0)
                return nil
            }
            var parts: [String] = []
            // Tavily's synthesized answer is the cleanest thing to hand the model.
            if let answer = json["answer"] as? String, !answer.isEmpty {
                parts.append(String(answer.prefix(800)))
            }
            // Plus a few supporting result snippets — each CAPPED. News queries return multi-KB
            // content fields; an uncapped payload hit 11 KB and overflowed Apple's 4096-token
            // context, so the turn errored and the fallback answered WITHOUT the search results
            // (heard as "it answered from memory"). The reply is spoken in 2-3 sentences; a few
            // hundred chars per result is plenty for every backend.
            if let results = json["results"] as? [[String: Any]] {
                for r in results.prefix(4) {
                    guard let content = (r["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty else { continue }
                    let title = (r["title"] as? String) ?? ""
                    let snippet = String(content.prefix(350))
                    parts.append(title.isEmpty ? snippet : "\(title): \(snippet)")
                }
            }
            let combined = String(parts.joined(separator: "\n").prefix(2600))
            if !combined.isEmpty {
                NSLog("[OV] Tavily hit: %d chars (%d results) for \"%@\"", combined.count, (json["results"] as? [[String: Any]])?.count ?? 0, query)
            }
            return combined.isEmpty ? nil : combined
        } catch {
            NSLog("[OV] Tavily error: %@", "\(error)")
            return nil
        }
    }

    // MARK: - Keenable (opt-in)

    /// Own session so the short timeout caps the whole call, not just the gap between packets:
    /// a slow or rate-limited reply mustn't hold up the spoken answer before DuckDuckGo runs.
    private static let keenableSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = KeenableSearch.timeout
        config.timeoutIntervalForResource = KeenableSearch.timeout
        return URLSession(configuration: config)
    }()

    private static func keenableSearch(_ query: String) async -> String? {
        let (enabled, key) = await MainActor.run {
            (SettingsManager.shared.settings.keenableSearchEnabled,
             SettingsManager.shared.settings.keenableAPIKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard enabled else { return nil }
        do {
            let (data, response) = try await keenableSession.data(for: KeenableSearch.request(query: query, apiKey: key))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch KeenableSearch.parse(data, status: status) {
            case .text(let text, let count):
                NSLog("[OV] Keenable hit: %d chars (%d results) for \"%@\"", text.count, count, query)
                return text
            case .noResults:
                NSLog("[OV] Keenable: no results for \"%@\"", query)
                return nil
            case .failed:
                NSLog("[OV] Keenable unavailable (HTTP %d)", status)
                return nil
            }
        } catch {
            NSLog("[OV] Keenable error: %@", "\(error)")
            return nil
        }
    }

    // MARK: - Stage 1: Instant Answer API

    private static func instantAnswer(_ query: String) async -> String? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.duckduckgo.com/?q=\(encoded)&format=json&no_html=1&skip_disambig=1") else {
            return nil
        }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            if let answer = json["Answer"] as? String, !answer.isEmpty { return answer }
            if let abstract = json["AbstractText"] as? String, !abstract.isEmpty {
                let source = json["AbstractSource"] as? String ?? ""
                return source.isEmpty ? abstract : "\(abstract) (via \(source))"
            }
            if let topics = json["RelatedTopics"] as? [[String: Any]] {
                let summaries = topics.prefix(3).compactMap { $0["Text"] as? String }.filter { !$0.isEmpty }
                if !summaries.isEmpty { return summaries.joined(separator: ". ") }
            }
            return nil
        } catch {
            return nil
        }
    }

    // MARK: - Stage 2: real search results (HTML)

    private static func htmlResults(_ query: String) async -> String {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://html.duckduckgo.com/html/?q=\(encoded)") else {
            return ""
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        // A browser User-Agent is required — the endpoint returns empty/blocked without one.
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let html = String(data: data, encoding: .utf8) else {
                NSLog("[OV] web search (html): unavailable (HTTP %d)", (response as? HTTPURLResponse)?.statusCode ?? 0)
                return ""
            }
            let snippets = parseSnippets(from: html, limit: 5)
            if snippets.isEmpty {
                NSLog("[OV] web search (html): no snippets parsed for \"%@\"", query)
                return ""
            }
            return snippets.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        } catch {
            NSLog("[OV] web search (html) failed: %@", "\(error)")
            return ""
        }
    }

    /// Extract the `result__snippet` text blocks from DuckDuckGo's HTML results page.
    private static func parseSnippets(from html: String, limit: Int) -> [String] {
        // Snippets look like: <a class="result__snippet" ...> TEXT </a>
        let pattern = "class=\"result__snippet\"[^>]*>(.*?)</a>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var results: [String] = []
        for match in regex.matches(in: html, options: [], range: range) {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: html) else { continue }
            let clean = stripHTML(String(html[r]))
            if clean.count > 20 { results.append(clean) }   // skip empty/tiny fragments
            if results.count >= limit { break }
        }
        return results
    }

    /// Strip HTML tags and decode the common entities DuckDuckGo emits.
    private static func stripHTML(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
                        "&#x27;": "'", "&#39;": "'", "&#x2F;": "/", "&nbsp;": " "]
        for (k, v) in entities { out = out.replacingOccurrences(of: k, with: v) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Keenable request and response

/// Keenable's REST search (https://docs.keenable.ai/api-reference/search). Pure request building
/// and response mapping, kept apart from the network call so tests can feed it canned JSON.
///
/// Without a key it calls the public endpoint, which needs no account and is limited per IP
/// address. With a key it calls the keyed endpoint. On Keenable's default data policy the query
/// is logged either way (https://docs.keenable.ai/data-privacy).
enum KeenableSearch {

    static let keyedURL = URL(string: "https://api.keenable.ai/v1/search")!
    static let publicURL = URL(string: "https://api.keenable.ai/v1/search/public")!

    /// Seconds for the whole call. Short on purpose: the DuckDuckGo fallbacks still run after it.
    static let timeout: TimeInterval = 3.5

    /// Results handed to the model, and characters per result. Same budget as the Tavily path,
    /// which keeps the payload inside Apple Intelligence's 4096-token context.
    static let maxResults = 4
    static let snippetLength = 350
    static let maxTotalLength = 2600

    enum Outcome: Equatable {
        /// Text for the model, and how many results went into it.
        case text(String, count: Int)
        /// A valid reply with nothing usable in it.
        case noResults
        /// HTTP error (429 rate limit included) or a body that isn't a search response.
        case failed
    }

    static func request(query: String, apiKey: String) -> URLRequest {
        var request = URLRequest(url: apiKey.isEmpty ? publicURL : keyedURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if apiKey.isEmpty {
            // The public endpoint asks callers to name the app.
            request.setValue("OpenVision", forHTTPHeaderField: "X-Keenable-Title")
        } else {
            request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        }
        let body: [String: Any] = [
            "query": query,
            "mode": "realtime",
            "max_results": maxResults,
            "snippet_max_length": snippetLength,
            // Card links expire after a day; plain result URLs don't.
            "disable_cards": true
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func parse(_ data: Data, status: Int) -> Outcome {
        guard (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else {
            return .failed
        }
        var parts: [String] = []
        for r in results {
            let title = clean((r["title"] as? String) ?? "")
            let snippet = clean((r["snippet"] as? String) ?? "")
            guard !snippet.isEmpty else { continue }
            let capped = String(snippet.prefix(snippetLength))
            parts.append(title.isEmpty ? capped : "\(title): \(capped)")
            if parts.count == maxResults { break }
        }
        guard !parts.isEmpty else { return .noResults }
        return .text(String(parts.joined(separator: "\n").prefix(maxTotalLength)), count: parts.count)
    }

    /// Snippets can carry newlines and runs of spaces from the page; one line per result reads
    /// better when spoken and costs fewer tokens.
    private static func clean(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
