import Foundation

/// Tier-0 web search + URL fetch backed by DeepSeek's Search & Fetch APIs.
/// These are raw JSON endpoints (`POST /v1/tools/search`, `POST /v1/tools/fetch`)
/// using the same Bearer auth as the DeepSeek model API. No DOM scraping, no bot walls.
public enum DeepSeekSearchAPI {
    private static let base = "https://api.deepseek.com/v1/tools"

    private static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "sparkbar.enableDeepSeekSearchAPI") as? Bool ?? true
    }

    private static func apiKey() -> String {
        // Reuse the DeepSeek provider key: env -> Keychain -> UserDefaults (mirrors LLM auth).
        KeychainHelper.loadKey(for: "deepseek").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns a Markdown list of results, or `nil` if the key is missing or the request fails
    /// (callers then fall through to their existing backends).
    public static func search(query: String, count: Int = 8) async -> String? {
        guard isEnabled else { return nil }
        let key = apiKey()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !q.isEmpty, let url = URL(string: "\(base)/search") else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "query": q,
            "count": count,
            "need_content": false
        ])

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              !results.isEmpty else { return nil }

        var lines: [String] = []
        for r in results.prefix(count) {
            let title = r["title"] as? String ?? ""
            let url = r["url"] as? String ?? ""
            let snippet = r["snippet"] as? String ?? (r["summary"] as? String ?? "")
            let authority = r["authority"] as? Int ?? -1
            let score = r["rerank_score"] as? Double ?? 0
            let date = r["date"] as? String ?? ""
            guard !title.isEmpty || !url.isEmpty else { continue }

            var line = "• \(title)"
            if !date.isEmpty { line += " (\(date.prefix(10)))" }
            line += "\n  URL: \(url)"
            if authority >= 0 || score > 0 {
                line += "  [auth \(authority) / rel \(String(format: "%.1f", score))]"
            }
            if !snippet.isEmpty { line += "\n  Snippet: \(snippet)" }
            lines.append(line)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    /// Fetches a single URL as clean Markdown, or `nil` on missing key / failure.
    public static func fetch(urlString: String, maxChars: Int = 12000) async -> String? {
        guard isEnabled else { return nil }
        let key = apiKey()
        guard !key.isEmpty,
              let url = URL(string: urlString),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let endpoint = URL(string: "\(base)/fetch") else { return nil }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["url": urlString])

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let title = json["title"] as? String ?? ""
        let content = json["content"] as? String ?? ""
        let markdown = (title.isEmpty ? "" : "# \(title)\n\n") + content
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxChars))
    }
}
