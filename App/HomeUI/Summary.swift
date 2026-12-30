import ETCore
import Foundation

/// Where summaries come from: an OpenAI-compatible chat endpoint, called
/// with curl on the connected machine (so the key stays there and the endpoint
/// only has to be reachable from the server).
enum SummarySettings {
    static let endpointKey = "summaryEndpoint"
    static let keyFileKey = "summaryKeyFile"
    static let modelKey = "summaryModel"
    static let providerKey = "summaryProvider"

    /// Which model summarizes. Mac mini and Grok come from the connected
    /// server's summary.env (ET_SUMMARY_* and ET_GROK_*), so no key is
    /// typed on the phone; Custom is the endpoint typed here.
    enum Provider: String, CaseIterable, Identifiable {
        case local, grok, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .local: "Mac mini (local)"
            case .grok: "Grok (xAI subscription)"
            case .custom: "Custom endpoint"
            }
        }
        var label: String {
            switch self {
            case .local: "Mac mini"
            case .grok: "Grok"
            case .custom: "custom endpoint"
            }
        }
        /// Variable prefix in summary.env.
        var envPrefix: String { self == .grok ? "ET_GROK" : "ET_SUMMARY" }
    }

    static var endpoint: String { value(endpointKey) }
    static var keyFile: String { value(keyFileKey) }
    static var model: String { value(modelKey) }
    /// Before the picker existed, a typed endpoint meant Custom.
    static var provider: Provider {
        Provider(rawValue: value(providerKey)) ?? (endpoint.isEmpty ? .local : .custom)
    }
    static var isConfigured: Bool { provider == .custom && !endpoint.isEmpty }

    /// The full URL: a bare host:port gets /v1/chat/completions.
    static var url: String {
        var url = endpoint
        if !url.contains("://") { url = "http://" + url }
        if !url.hasSuffix("/chat/completions") {
            url = url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            url += url.hasSuffix("/v1") ? "/chat/completions" : "/v1/chat/completions"
        }
        return url
    }

    private static func value(_ key: String) -> String {
        (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let prompt = """
    You read a coding assistant's latest reply aloud to its user, who is listening, not reading. \
    Summarize it in 2 to 4 short spoken sentences: what was done or found, any problem, and what the \
    user should do next. Plain speech only: no code, no markdown, no lists, no file paths unless \
    essential (say them naturally, like "key row dot swift"). Don't start with "The assistant".
    """
}

enum SummaryError: LocalizedError {
    case notConfigured, notConnected
    /// The agent's short name ("Claude", "Grok", "Agent").
    case noReply(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: SummarySettings.provider == .grok
            ? "Grok isn't set up on the server (ET_GROK_URL in summary.env)"
            : "No summary model set up: see ⋯ → Read aloud"
        case .notConnected: "Not connected"
        case .noReply(let agent): "No \(agent) reply found in this window"
        case .failed(let message): message
        }
    }
}

// MARK: - The summary model and the Logbook's turns, for the iPhone and the Mac

extension AgentDesk {
    /// One chat completion on the summary model (SummarySettings), via curl
    /// on the hub: summaries and the Copilot.
    func complete(system: String, user text: String, maxTokens: Int) async throws -> String {
        guard let hub = hubName else { throw SummaryError.notConnected }
        let provider = SummarySettings.provider
        var body: [String: Any] = [
            "messages": [["role": "system", "content": system], ["role": "user", "content": text]],
            // Grok models may reason first, and that counts against the limit.
            "max_tokens": provider == .grok ? max(4000, maxTokens * 4) : maxTokens,
            "temperature": 0.3,
        ]
        // The Mac mini's llama-server / Qwen: answer directly, no thinking
        // pass. Another server may refuse a field it doesn't know.
        if provider == .local { body["chat_template_kwargs"] = ["enable_thinking": false] }
        if SummarySettings.isConfigured, !SummarySettings.model.isEmpty {
            body["model"] = SummarySettings.model
        } else if !SummarySettings.isConfigured {
            // Filled in on the server from <prefix>_MODEL; llama-server
            // takes an empty one.
            body["model"] = "__ET_MODEL__"
        }
        // A long request goes to a file first (Board #188).
        let payload = ScriptPayload(base64: try JSONSerialization.data(withJSONObject: body).base64EncodedString())
        do {
            for write in payload.writes {
                let (output, code) = try await run(write, on: hub)
                guard code == 0 else {
                    log.add("Summary request not written (exit \(code)): \(output.prefix(300))")
                    throw SummaryError.failed("Couldn't send the request to the server")
                }
                try Task.checkCancellation()
            }
        } catch {
            if let discard = payload.discard { _ = try? await run(discard, on: hub) }
            throw error
        }
        var script = payload.setup + "k=; m=; "
        if SummarySettings.isConfigured {
            // Set in the app.
            script += "u=\(Shell.quote(SummarySettings.url)); "
            if !SummarySettings.keyFile.isEmpty {
                script += "f=\(Shell.quotePath(SummarySettings.keyFile)); k=$(sed -n 's/^[A-Za-z_]*KEY=//p' \"$f\" | head -1); " +
                    "[ -n \"$k\" ] || k=$(cat \"$f\"); "
            }
        } else {
            // The server's own file (<prefix>_URL, _KEY or _KEY_CMD, _MODEL),
            // so the key never has to be typed on the phone. _KEY_CMD prints
            // a fresh token (Grok: Hermes's xAI sign-in).
            let p = provider.envPrefix
            script += "u=; c=; for f in \"${XDG_CONFIG_HOME:-$HOME/.config}/et/summary.env\" /run/secrets/rendered/et-summary.env; do " +
                "[ -r \"$f\" ] || continue; u=$(sed -n 's/^\(p)_URL=//p' \"$f\" | head -1); " +
                "k=$(sed -n 's/^\(p)_KEY=//p' \"$f\" | head -1); c=$(sed -n 's/^\(p)_KEY_CMD=//p' \"$f\" | head -1); " +
                "m=$(sed -n 's/^\(p)_MODEL=//p' \"$f\" | head -1); break; done; " +
                "[ -n \"$u\" ] || { echo ET_NO_SUMMARY_CONFIG; exit 3; }; " +
                "if [ -n \"$c\" ]; then k=$(\"$c\" 2>/dev/null | tail -n 1); " +
                "[ -n \"$k\" ] || { echo ET_KEY_CMD_FAILED; \"$c\" 2>&1 | tail -n 3; exit 4; }; fi; "
        }
        // Model names are plain [A-Za-z0-9._-], safe inside sed.
        script += Shell.bearerFile +
            "\(payload.feed) | " +
            "sed \"s/__ET_MODEL__/$m/\" | " +
            "curl -sS -m 120 -H 'Content-Type: application/json' -H \"@$h\" -d @- \"$u\"; c=$?; rm -f \"$h\"; exit $c"
        let started = Date()
        let (output, code) = try await run(script, on: hub)
        try Task.checkCancellation()
        if code == 3, output.contains("ET_NO_SUMMARY_CONFIG") { throw SummaryError.notConfigured }
        if code == 4, output.hasPrefix("ET_KEY_CMD_FAILED") {
            log.add("Summary key command failed: \(output.suffix(300))")
            throw SummaryError.failed(provider == .grok
                ? "Grok sign-in failed: run hermes auth add xai-oauth on the server"
                : "The summary key command failed")
        }
        guard code == 0, let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            log.add("Summary failed (exit \(code)): \(output.prefix(300))")
            throw SummaryError.failed(code == 0 ? "Unexpected answer from the summary model" : "Summary model unreachable: \(output.prefix(120))")
        }
        // OpenAI style: {"error": {"message": …}}; xAI: {"error": "…"}.
        if let error = json["error"] as? [String: Any] {
            throw SummaryError.failed("Summary model: \(error["message"] as? String ?? "error")")
        }
        if let error = json["error"] as? String {
            throw SummaryError.failed("Summary model: \(error)")
        }
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              var summary = message["content"] as? String else {
            throw SummaryError.failed("Unexpected answer from the summary model")
        }
        // Some models still emit a thinking block.
        if let end = summary.range(of: "</think>") { summary = String(summary[end.upperBound...]) }
        summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        log.add("Summary in \(String(format: "%.1f", Date().timeIntervalSince(started))) s (\(text.count) chars in)")
        guard !summary.isEmpty else { throw SummaryError.failed("The summary model returned nothing") }
        return summary
    }

    /// A transcript's turns as the archive has them now: its last 3 MB, or
    /// more when those have no prompt. Of Pi's, the branch it is at.
    func logbookTurns(_ key: LogbookKey) async throws -> [Transcript.Turn] {
        guard archiveHost() != nil else { throw SummaryError.failed("No archive machine connected") }
        let transcript = LogbookTranscript(key: key, agent: feed.transcriptAgent(key), readers: EtLinkTurns.reader,
                                           archive: { [weak self] in self?.archiveHost() }, log: { [weak self] in self?.log.add($0) })
        defer { transcript.stop() }
        transcript.select(leaf: logbook.branch(key))
        transcript.start(size: feed.transcriptBytes(key))
        let deadline = Date.now.addingTimeInterval(30)
        while !transcript.complete || !transcript.onBranch, transcript.error == nil {
            guard Date.now < deadline else { throw SummaryError.failed("The Logbook took too long to send the transcript") }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let error = transcript.error { throw SummaryError.failed("Logbook: \(error)") }
        // The replies before the first prompt of the loaded part.
        return transcript.turns.filter { $0.id != Transcript.leadingTurnID }
    }
}
