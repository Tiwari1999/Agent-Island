import Foundation

/// Grok CLI sessions. Running ones are in `~/.grok/active_sessions.json` (id, pid, cwd); every
/// prompt is a line in `~/.grok/sessions/<percent-encoded cwd>/prompt_history.jsonl`.
/// Its transcript sits in the daemon's SQLite, so context is unknown; working comes from its hooks.
struct GrokSource: AgentSource {
    let vendor: Vendor = .grok

    private var root: String { Home.path + "/.grok" }

    var isAvailable: Bool { FileManager.default.fileExists(atPath: root + "/sessions") }

    struct Session { var cwd: String; var first: String?; var last: String?; var at: Date? }

    func discover() -> [Agent] {
        guard isAvailable else { return [] }
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-Self.maxAge)

        var live: [String: (pid: Int, cwd: String?)] = [:]
        if let data = fm.contents(atPath: root + "/active_sessions.json"),
           let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for s in list {
                // shortcut: pid reuse is not checked against pid_start; read it if a dead session ever lingers.
                guard let id = s["session_id"] as? String, let pid = s["pid"] as? Int,
                      Proc.alive(pid) else { continue }
                live[id] = (pid, s["cwd"] as? String)
            }
        }

        var sessions: [String: Session] = [:]
        let dir = root + "/sessions"
        for enc in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
            let path = dir + "/" + enc + "/prompt_history.jsonl"
            guard let m = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                  m > cutoff, let cwd = enc.removingPercentEncoding else { continue }
            Self.parse(Self.read(path: path, mtime: m), cwd: cwd, into: &sessions)
        }
        // A session opened a moment ago has typed nothing yet, but it is running.
        for (id, l) in live where sessions[id] == nil {
            sessions[id] = Session(cwd: l.cwd ?? Home.path)
        }

        return sessions.compactMap { id, s in
            if s.at.map({ $0 < cutoff }) ?? false, live[id] == nil { return nil }
            return Agent(
                sessionId: id, name: nil, cwd: s.cwd,
                // Grok runs Claude Code's hooks, so the hook stream decides working; this is only the fallback.
                state: live[id] == nil ? nil : "idle",
                status: nil, pid: live[id]?.pid, vendor: .grok,
                lastActiveOverride: s.at,
                titleOverride: s.first ?? (s.cwd as NSString).lastPathComponent + " session",
                promptOverride: s.last)
        }
    }

    private static var cache: [String: (mtime: Date, text: String)] = [:]

    private static func read(path: String, mtime: Date) -> String {
        if let hit = cache[path], hit.mtime == mtime { return hit.text }
        let text = Tail.read(path: path, bytes: 2 * 1024 * 1024)
        cache[path] = (mtime, text)
        return text
    }

    static func parse(_ text: String, cwd: String, into out: inout [String: Session]) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["session_id"] as? String, obj["is_bash"] as? Bool != true,
                  let t = obj["prompt"] as? String, let p = PromptText.humanLine(t) else { continue }
            var s = out[id] ?? Session(cwd: cwd)
            if s.first == nil { s.first = String(p.prefix(60)) }
            s.last = p.count > 120 ? String(p.prefix(120)) + "…" : p
            s.at = (obj["timestamp"] as? String).flatMap(iso.date(from:)) ?? s.at
            out[id] = s
        }
    }
}
