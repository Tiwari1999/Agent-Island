import Foundation

/// Cursor sessions, from the per-session directories it keeps under `~/.cursor/chats`.
///
/// `<workspace-hash>/<session-uuid>/meta.json` carries a human title, the cwd and both
/// timestamps — more than Claude Code exposes, where the title has to be grepped out of a
/// transcript. `prompt_history.json` alongside it holds the instructions already extracted.
struct CursorSource: AgentSource {
    let vendor: Vendor = .cursor

    private var root: String { Home.path + "/.cursor/chats" }
    /// ACP clients (MonoCode) get their own store, with only cwd and title in meta.json.
    private var acpRoot: String { Home.path + "/.cursor/acp-sessions" }

    var isAvailable: Bool {
        FileManager.default.fileExists(atPath: root) || FileManager.default.fileExists(atPath: acpRoot)
    }

    func discover() -> [Agent] {
        guard isAvailable else { return [] }
        // A chat, not a working session: keep two days rather than ten, and cap the result so a
        // burst of one-liners cannot bury the agents that matter.
        let cutoff = Date().addingTimeInterval(-2 * 24 * 3600)
        let cap = 12
        let fm = FileManager.default
        let running = Self.runningSessions()
        Self.refreshIndex()
        var agents: [Agent] = []

        // Hundreds of sessions accumulate here, so filter on directory mtime before reading
        // any JSON — the window discards almost all of them for the cost of a stat.
        for ws in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            let wsPath = "\(root)/\(ws)"
            guard let sessions = try? fm.contentsOfDirectory(atPath: wsPath) else { continue }
            for session in sessions {
                let dir = "\(wsPath)/\(session)"
                guard let attrs = try? fm.attributesOfItem(atPath: dir),
                      let mtime = attrs[.modificationDate] as? Date, mtime > cutoff else { continue }
                guard let data = fm.contents(atPath: "\(dir)/meta.json"),
                      let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { continue }
                // A session with no conversation is an empty shell Cursor left behind.
                guard (meta["hasConversation"] as? Bool) ?? false else { continue }

                let cwd = meta["cwd"] as? String
                // A directory that no longer exists cannot be opened or resumed, so the row
                // would be a dead end. Scratch directories are the common case.
                if let c = cwd, !fm.fileExists(atPath: c) { continue }
                let updated = (meta["updatedAtMs"] as? NSNumber).map {
                    Date(timeIntervalSince1970: $0.doubleValue / 1000)
                } ?? mtime
                let live = cwd.flatMap { running[$0] }   // claimed below, once, per cwd
                guard Self.isUserDriven(dir: dir, title: meta["title"] as? String) else { continue }
                let activity = Self.activity(sessionId: session)
                let prompt = Self.lastPrompt(dir: dir)
                // Cursor names a chat only once it has summarised it, so fall back to what the
                // user actually opened with — a bare UUID names nothing.
                // Typed intermediates so the type-checker does not have to solve a four-way
                // ?? chain of closures at once — that timed out on Swift 6.2.
                let metaTitle: String? = (meta["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let promptTitle: String? = prompt.map { String($0.prefix(52)) }
                let cwdTitle: String? = cwd.map { ($0 as NSString).lastPathComponent + " chat" }
                let title = metaTitle
                    ?? Self.firstInstruction(sessionId: session)
                    ?? promptTitle
                    ?? cwdTitle
                let said = prompt ?? Self.lastInstruction(sessionId: session)

                agents.append(Agent(
                    sessionId: session,
                    name: nil,
                    cwd: cwd,
                    state: activity ?? (live != nil ? "idle" : nil),
                    status: nil,
                    pid: live,
                    // resolved below: only one chat per cwd may keep it
                    vendor: .cursor,
                    lastActiveOverride: updated,
                    titleOverride: title,
                    // A one-turn chat would otherwise print the same sentence twice.
                    promptOverride: Self.echoes(said, title) ? nil : said))
            }
        }
        let mono = MonoCode.sessionIDs()
        for session in (try? fm.contentsOfDirectory(atPath: acpRoot)) ?? [] {
            let dir = "\(acpRoot)/\(session)"
            let wal = dir + "/store.db-wal"
            let db = fm.fileExists(atPath: wal) ? wal : dir + "/store.db"   // the WAL moves on every write
            guard let mtime = (try? fm.attributesOfItem(atPath: db))?[.modificationDate] as? Date,
                  mtime > cutoff,
                  let data = fm.contents(atPath: dir + "/meta.json"),
                  let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let title = meta["title"] as? String ?? ""
            // A MonoCode tab lists from its first turn; anything else waits for Cursor to name it.
            guard mono.contains(session) || Self.isACPChat(title: title) else { continue }
            let cwd = meta["cwd"] as? String
            if let c = cwd, !fm.fileExists(atPath: c) { continue }
            let live = cwd.flatMap { running[$0] }
            // A turn writes the store about once a second (measured) and stops when it ends.
            let busy = Date().timeIntervalSince(mtime) < 8
            var a = Agent(sessionId: session, name: nil, cwd: cwd,
                          state: busy ? "busy" : "idle", status: nil, pid: live, vendor: .cursor,
                          lastActiveOverride: mtime, titleOverride: Self.isACPChat(title: title) ? title : nil)
            a.exactState = true
            agents.append(a)
        }
        Self.retainText(Set(agents.map(\.sessionId)))
        return Self.claimPids(agents)
            .sorted { ($0.lastActiveOverride ?? .distantPast) > ($1.lastActiveOverride ?? .distantPast) }
            .prefix(cap)
            .map { $0 }
    }

    /// Liveness, from the append-only transcript Cursor writes per session.
    ///
    /// Hooks are the official signal and are registered, but they only fire for interactive
    /// sessions — a headless run emits nothing, so hooks alone would leave those rows dead.
    /// The transcript is written either way: a recent append means the agent is working, and a
    /// trailing `turn_ended` means it has stopped and is waiting.
    ///
    /// Indexed once per refresh rather than probed per session: there are ~600 transcripts, and
    /// two subprocess spawns each took discovery from 0.6s to 4.3s.
    private static var index: [String: String] = [:]
    private static var indexedAt = Date.distantPast

    private static func refreshIndex() {
        guard Date().timeIntervalSince(indexedAt) > 30 else { return }
        indexedAt = Date()
        let root = Home.path + "/.cursor/projects"
        // Wider than the two-day session window on purpose: a chat directory can be touched
        // long after its transcript was last written. In-process walk; this was a `find` spawn.
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        var map: [String: String] = [:]
        if let e = FileManager.default.enumerator(atPath: root) {
            for case let f as String in e where f.hasSuffix(".jsonl")
                && f.contains("/agent-transcripts/") {
                let path = root + "/" + f
                guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[
                    .modificationDate] as? Date, m > cutoff else { continue }
                let session = (path as NSString).deletingLastPathComponent
                map[(session as NSString).lastPathComponent] = path
            }
        }
        if !map.isEmpty { index = map }
    }

    private static func activity(sessionId: String) -> String? {
        guard let path = index[sessionId],
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        // Only read the file at all when it was touched recently; a stale one is idle by
        // definition and its contents cannot change that.
        guard Date().timeIntervalSince(mtime) < 30 else { return "idle" }
        let ended = lastLine(path).contains("turn_ended")
        return ended ? "idle" : "busy"
    }

    /// Read the tail in-process rather than spawning `tail`.
    private static func lastLine(_ path: String) -> String {
        guard let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let back = UInt64(min(size, 2048))
        try? h.seek(toOffset: size - back)
        let data = h.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?
            .split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
    }


    /// The first thing the user asked, read from the session transcript.
    ///
    /// A chat gets a `title` only once Cursor has summarised it, and `prompt_history.json` is
    /// not always written — leaving a bare UUID on the row, which names nothing.
    static func firstInstruction(sessionId: String) -> String? {
        instruction(sessionId: sessionId, fromEnd: false)
    }

    /// The most recent thing the user asked — the `You:` line, so a Cursor row carries the same
    /// three lines a Claude row does instead of a hole where its prompt should be.
    static func lastInstruction(sessionId: String) -> String? {
        instruction(sessionId: sessionId, fromEnd: true)
    }

    /// Both ends of a transcript, parsed once per file version.
    ///
    /// A transcript is append-only, so a file whose mtime has not moved cannot have new answers.
    /// Re-reading twelve of them on every refresh was the single largest cost in discovery.
    private static var textCache: [String: (mtime: Date, first: String?, last: String?)] = [:]

    static func retainText(_ ids: Set<String>) {
        textCache = textCache.filter { ids.contains($0.key) }
    }

    private static func instruction(sessionId: String, fromEnd: Bool) -> String? {
        guard let path = index[sessionId] else { return nil }
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate]
                     as? Date) ?? .distantPast
        if let hit = textCache[sessionId], hit.mtime == mtime { return fromEnd ? hit.last : hit.first }
        let first = scan(path: path, fromEnd: false)
        let last = scan(path: path, fromEnd: true)
        textCache[sessionId] = (mtime, first, last)
        return fromEnd ? last : first
    }

    private static func scan(path: String, fromEnd: Bool) -> String? {
        // Only the end that is being asked for: a transcript's middle never holds either answer.
        let text = fromEnd ? Tail.read(path: path, bytes: 256 * 1024)
                           : Tail.head(path: path, bytes: 256 * 1024)
        guard !text.isEmpty else { return nil }
        let all = text.split(whereSeparator: \.isNewline)
        let window = fromEnd ? Array(all.suffix(80).reversed()) : Array(all.prefix(40))
        for line in window {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            let role = (obj["role"] as? String) ?? (obj["type"] as? String) ?? ""
            guard role.contains("user") else { continue }
            guard let body = Self.plainText(obj), !body.isEmpty else { continue }
            guard let one = PromptText.humanLine(body) else { continue }
            return one.count > 52 ? String(one.prefix(52)) + "…" : one
        }
        return nil
    }

    /// Whether two labels say the same thing, allowing for one being the truncated form.
    static func echoes(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        func key(_ s: String) -> String {
            String(s.replacingOccurrences(of: "…", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)).lowercased()
        }
        return key(a) == key(b)
    }


    /// Pull readable text out of an entry, whose content may be a string or an array of blocks.
    private static func plainText(_ obj: [String: Any]) -> String? {
        if let t = obj["text"] as? String { return t }
        let message = obj["message"] as? [String: Any] ?? obj
        if let t = message["content"] as? String { return t }
        if let blocks = message["content"] as? [[String: Any]] {
            let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: " ")
            return text.isEmpty ? nil : text
        }
        return nil
    }

    /// prompt_history.json is a plain array of the instructions given, newest last.
    private static func lastPrompt(dir: String) -> String? {
        guard let data = FileManager.default.contents(atPath: "\(dir)/prompt_history.json"),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String],
              var last = list.last, !last.isEmpty else { return nil }
        last = last.split(whereSeparator: \.isNewline).first.map(String.init) ?? last
        return last.count > 120 ? String(last.prefix(120)) + "…" : last
    }

    /// Whether a human started this chat, rather than an agent spawning `cursor-agent -p`.
    ///
    /// Claude drives Cursor headlessly for its own subagent work, and those runs are effectively
    /// unlimited — 193 of the 198 sessions on this machine in a fortnight. Left in, they bury the
    /// user's own work in a panel that exists to show it.
    ///
    /// `prompt_history.json` is the only positive evidence of a person typing: the IDE writes it
    /// on submit. A title is not enough — Cursor summarises headless runs too — and a live
    /// process cannot be attributed to one session, because agents in a shared repo report the
    /// same working directory and none of them holds its transcript open.
    /// Cursor names an ACP chat after its first reply; MonoCode's title helper gets named by its own JSON answer.
    static func isACPChat(title: String) -> Bool { !title.isEmpty && !title.hasPrefix("{") }

    /// A prompt typed in the composer writes prompt_history.json; one given on the command line only
    /// gets a title, which Cursor never gives a headless `-p` run (none of 1,162 here had one).
    static func isUserDriven(dir: String, title: String?) -> Bool {
        FileManager.default.fileExists(atPath: dir + "/prompt_history.json") || !(title ?? "").isEmpty
    }

    /// One process, one row. `Cwd.map` resolves a working directory to a single pid, so every
    /// chat open in the same repo was handed that pid and every one of them then offered a
    /// precise jump to it — four rows, one real target, three wrong landings.
    ///
    /// The most recently updated chat in a directory is the one that process is almost certainly
    /// serving, so it keeps the pid; its siblings give theirs up rather than claim a jump that
    /// would land somewhere else. A row without a pid still lists, still reads, and offers the
    /// directory instead of a wrong tab.
    static func claimPids(_ agents: [Agent]) -> [Agent] {
        var bestByPid: [Int: String] = [:]      // pid -> the session that keeps it
        for a in agents {
            guard let pid = a.pid else { continue }
            guard let held = bestByPid[pid] else { bestByPid[pid] = a.sessionId; continue }
            let heldAt = agents.first { $0.sessionId == held }?.lastActiveOverride ?? .distantPast
            if (a.lastActiveOverride ?? .distantPast) > heldAt { bestByPid[pid] = a.sessionId }
        }
        return agents.map { a in
            guard let pid = a.pid, bestByPid[pid] != a.sessionId else { return a }
            var stripped = a
            stripped.pid = nil
            stripped.pidTakenBySibling = true
            return stripped
        }
    }

    private static func runningSessions() -> [String: Int] {
        // cursor-agent's comm is the launcher's basename ("agent") or the interpreter ("node"),
        // so candidates are confirmed by argv — still zero spawns, just one sysctl per candidate.
        let candidates = Proc.all().filter { ["agent", "cursor-agent", "node"].contains($0.value) }
        let pids = candidates.keys.map(Int.init).filter { pid in
            // worker-server is a daemon each agent leaves behind; orphaned, it claimed the newest chat.
            guard let argv = Proc.argsEnv(pid: pid)?.argv, !argv.contains("worker-server") else { return false }
            return argv.contains { $0.contains("cursor-agent") }
        }
        // The launcher can run node as a child in the same cwd (ACP does); two pids there bind neither.
        let outer = Set(pids)
        return Cwd.map(pids: pids.filter { Proc.parent(pid: $0).map { !outer.contains($0) } ?? true })
    }
}

/// Claude Code sessions, read from what Claude itself writes — transcripts, jobs, and the
/// process table. This replaced `claude agents --json`, which spawned a 373 MB Node process on
/// every refresh and reported fewer sessions than the transcripts hold.
struct ClaudeSource: AgentSource {
    let vendor: Vendor = .claude

    private var projects: String { Home.path + "/.claude/projects" }

    var isAvailable: Bool { FileManager.default.fileExists(atPath: projects) }

    /// cwd per session, keyed on transcript mtime — an unchanged file cannot move directories.
    /// Two formatters because the flag is not optional: one parses fractional seconds, the
    /// other whole ones, and neither accepts the shape the other was built for.
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoWhole = ISO8601DateFormatter()
    static func iso(_ s: String) -> Date? { isoFrac.date(from: s) ?? isoWhole.date(from: s) }

    private static var cwdCache: [String: (mtime: Date, cwd: String?)] = [:]

    /// `claude -p` runs (Agent SDK, other tools' helpers, our own Explain) write transcripts too.
    /// The entrypoint never changes, so it is read once per session and the answer kept.
    private static var headless: [String: Bool] = [:]
    /// A stream-json session (MonoCode) also opens with queue lines, so a queue file is one with nothing else.
    static func onlyQueueLines(path: String) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int ?? .max
        guard size < 8192 else { return false }   // read whole, so no cut line hides a conversation
        return Tail.head(path: path, bytes: 8192).split(whereSeparator: \.isNewline)
            .allSatisfy { $0.contains("\"type\":\"queue-operation\"") }
    }

    static func isHeadless(path: String, id: String) -> Bool {
        if let known = headless[id] { return known }
        // The first entrypoint sits after the opening metadata lines, ~11 KB in on real files.
        let head = Tail.head(path: path, bytes: 32 * 1024)
        guard head.contains("\"entrypoint\":\"") else { return false }   // undecided: ask again later
        let v = head.contains("\"entrypoint\":\"sdk-")
        headless[id] = v
        return v
    }

    func discover() -> [Agent] {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-10 * 24 * 3600)

        // Background jobs are authoritative for name and blocked/failed state.
        struct Job { var name: String?; var state: String?; var cwd: String?; var at: Date? }
        var jobs: [String: Job] = [:]
        let jobsDir = Home.path + "/.claude/jobs"
        for dir in (try? fm.contentsOfDirectory(atPath: jobsDir)) ?? [] {
            guard let data = fm.contents(atPath: "\(jobsDir)/\(dir)/state.json"),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sid = o["sessionId"] as? String else { continue }
            jobs[sid] = Job(name: o["name"] as? String,
                            state: o["state"] as? String,
                            cwd: o["cwd"] as? String,
                            // Every job file writes fractional seconds ("…:27.504Z"), which a
                            // default ISO8601DateFormatter cannot read — so every blocked job
                            // came through with no last-active time at all.
                            at: (o["updatedAt"] as? String).flatMap(Self.iso))
        }

        // Who is running what: argv carries `--resume <id>`; a fresh session has no argv mark
        // and is bound only when its directory identifies it uniquely — never guessed.
        let pids = Proc.pids(named: ["claude"])
        ProcEnv.prime(pids: pids)
        var bySession: [String: Int] = [:]
        var unbound: [Int] = []
        for pid in pids {
            if let sid = ProcEnv.info(pid: pid).resumeSession { bySession[sid] = pid }
            else { unbound.append(pid) }
        }
        let cwdOf = Cwd.map(pids: unbound)   // cwd -> pid, only where unique
        // MonoCode drives claude headless (entrypoint sdk-cli); remembered, so its rows outlive the process.
        for (sid, pid) in bySession where ProcEnv.info(pid: pid).uiDriven { Self.headless[sid] = false }

        let mono = MonoCode.sessionIDs()
        // Sessions a human is live in: bound from argv here, plus the ones only the CLI can
        // map. Asked for while any session is still unbound, which is exactly the case a
        // freshly resumed chat creates, and the pid set gates the spawn so a steady desk is free.
        var liveChats = Set(bySession.keys)
        if !unbound.isEmpty {
            _ = ClaudeAgents.pids(needed: true, live: Set(pids))
            liveChats.formUnion(ClaudeAgents.liveInteractive())
        }

        // Sessions are transcript files; recency is the file's own mtime.
        var found: [String: (path: String, mtime: Date)] = [:]
        for dir in (try? fm.contentsOfDirectory(atPath: projects)) ?? [] {
            for f in (try? fm.contentsOfDirectory(atPath: "\(projects)/\(dir)")) ?? []
            where f.hasSuffix(".jsonl") {
                let path = "\(projects)/\(dir)/\(f)"
                guard let mtime = (try? fm.attributesOfItem(atPath: path))?[.modificationDate]
                        as? Date, mtime > cutoff else { continue }
                // Queue files share the directory and the .jsonl suffix but hold no
                // conversation; as rows they render as bare UUIDs.
                if Tail.head(path: path, bytes: 256).contains("\"type\":\"queue-operation\""),
                   Self.onlyQueueLines(path: path) {
                    continue
                }
                let id = String(f.dropLast(6))
                // A background job is one the user started, however it records its entrypoint; so is a MonoCode tab.
                // So is a session someone is sitting in: a chat resumed from the `claude --resume`
                // list keeps the `sdk-cli` entrypoint of whatever spawned it, and hiding every
                // sdk session on that basis hid the resumed chat along with the tool calls. If a
                // live interactive process owns it, a human is using it — that settles it.
                if jobs[id] == nil, !mono.contains(id), !liveChats.contains(id),
                   Self.isHeadless(path: path, id: id) { continue }
                found[id] = (path, mtime)
            }
        }


        var agents: [Agent] = []
        var emitted = Set<String>()
        for (sid, t) in found {
            let job = jobs[sid]
            var cwd = job?.cwd
            if cwd == nil {
                if let hit = Self.cwdCache[sid], hit.mtime == t.mtime { cwd = hit.cwd }
                else {
                    cwd = Tail.lastValue(of: "cwd", in: Tail.read(path: t.path, bytes: 32768))
                    Self.cwdCache[sid] = (t.mtime, cwd)
                }
            }
            var pid = bySession[sid]
            if pid == nil, let c = cwd, let p = cwdOf[c],
               !found.contains(where: { $0.key != sid && Self.cwdCache[$0.key]?.cwd == c
                                        && bySession[$0.key] == nil }) {
                pid = p
            }
            let state: String?
            if let js = job?.state, js == "blocked" || js == "failed" { state = js }
            else if pid != nil {
                state = CodexSource.working(since: t.mtime, within: 120) ? "busy" : "idle"
            } else { state = nil }
            agents.append(Agent(sessionId: sid, name: job?.name, cwd: cwd,
                                state: state, status: nil, pid: pid))
            emitted.insert(sid)
        }
        // Blocked jobs are waiting on a human and must never vanish for being old.
        for (sid, job) in jobs where !emitted.contains(sid) {
            guard job.state == "blocked" || job.state == "failed" else { continue }
            agents.append(Agent(sessionId: sid, name: job.name, cwd: job.cwd,
                                state: job.state, status: nil, pid: nil,
                                lastActiveOverride: job.at))
        }
        Self.cwdCache = Self.cwdCache.filter { found[$0.key] != nil }
        return agents
    }
}

/// Authoritative session→pid for LIVE Claude sessions, from `claude agents --json`.
///
/// Discovery binds a pid from `--resume` in argv, or from a cwd only one session owns. A bare
/// `claude` started without `--resume` and sharing its directory with siblings matches neither,
/// so its only correct bind is the one a live hook makes in memory — and a relaunch drops that
/// while the process keeps running, which is why every idle session showed as background after a
/// rebuild. The hook spool cannot rebuild it either: its recorded ppid is a dead shell whose
/// ancestry is gone, and resolving it against today's table lands on the wrong live claude.
/// `claude agents` is the one source that maps these correctly. It spawns a heavy node process,
/// so it is throttled hard and consulted only while a session is otherwise unbound; once bound,
/// the pid persists in memory and this stays quiet.
enum ClaudeAgents {
    private static let lock = NSLock()
    private static var cache: [String: Int] = [:]
    private static var seeded = false
    private static var attempts = 0
    private static var lastAttempt = Date.distantPast
    /// The pid set the cache was built from; a change in it is what invalidates the cache.
    private static var lastLive: Set<Int> = []
    private static var interactive: Set<String> = []

    /// One authoritative read of session→pid, taken the first refresh that finds a session still
    /// unbound. It recovers the bare shared-directory sessions a relaunch orphans: their only
    /// correct bind was a live hook, gone with the old process.
    ///
    /// Re-seeded when the live `claude` pid set changes, not once per launch. Seeding once meant
    /// a session resumed afterwards — picked from the `claude --resume` list, so carrying no id
    /// in argv — never got a pid and never appeared. Keyed on the pid set rather than a timer so
    /// a steady desk still costs nothing: no new process, no spawn.
    static func pids(needed: Bool, live: Set<Int> = []) -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        if seeded, !live.isEmpty, live != lastLive {
            // A process appeared or went away, so the map is stale by definition.
            seeded = false
            attempts = 0
        }
        guard !seeded, needed else { return cache }
        // Retrying a failure was right; retrying it on EVERY refresh was not. This spawns a
        // 373 MB node process with an 8s timeout, and a refresh runs every couple of seconds —
        // so a persistently failing command would have piled those up until the machine
        // stopped. Three tries a launch, a minute apart, then it stays quiet.
        guard attempts < 3, Date().timeIntervalSince(lastAttempt) > 60 else { return cache }
        attempts += 1
        lastAttempt = Date()
        let out = Shell.runSync(Shell.claude, ["agents", "--json"], timeout: 8)
        guard let data = out.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            // Marking it seeded before the call meant one timeout, one PATH miss or one bad
            // parse left every shared-cwd session unbindable for the rest of the launch. A
            // failure earns a retry on the next refresh that still needs one.
            return cache
        }
        seeded = true
        lastLive = live
        var fresh: [String: Int] = [:]
        var inter: Set<String> = []
        for o in arr {
            guard let sid = o["sessionId"] as? String else { continue }
            if let pid = o["pid"] as? Int { fresh[sid] = pid }
            // A session someone is sitting in, as the CLI itself reports it. This is what
            // separates a chat the user resumed from the SDK calls a tool makes and drops.
            if (o["kind"] as? String) == "interactive" { inter.insert(sid) }
        }
        cache = fresh
        interactive = inter
        return cache
    }

    /// Session ids the CLI reports as live interactive sessions. Empty until the first seed, so
    /// callers must treat empty as "don't know yet" rather than "none".
    static func liveInteractive() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return interactive
    }
}
