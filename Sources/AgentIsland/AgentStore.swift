import AppKit
import Combine
import Foundation

struct Agent: Identifiable {
    let sessionId: String
    let name: String?
    let cwd: String?
    let state: String?
    let status: String?
    var pid: Int?
    /// Set when this row gave its process up to a sibling sharing the same directory. The row
    /// still lists and still reads; it just cannot offer a jump, and saying nothing made that
    /// look like a bug rather than a fact about two chats in one repo.
    var pidTakenBySibling = false

    /// Which tool is running this session. Absent when decoded from Claude's JSON, which
    /// predates multi-vendor support and does not report one.
    var vendor: Vendor = .claude
    /// Vendors other than Claude carry their own metadata, so they supply these at discovery
    /// rather than having them dug out of a transcript afterwards.
    var lastActiveOverride: Date?
    var titleOverride: String?
    var promptOverride: String?
    /// Vendors without a statusLine report context pressure at discovery instead.
    var contextPctOverride: Int?
    /// Set when this session lives on a machine reached over ssh.
    var remoteHost: String?
    /// Discovery measured this session's activity itself; hooks may add the tool but not the state.
    var exactState = false


    init(sessionId: String, name: String?, cwd: String?, state: String?, status: String?,
         pid: Int?, vendor: Vendor = .claude, lastActiveOverride: Date? = nil,
         titleOverride: String? = nil, promptOverride: String? = nil,
         contextPctOverride: Int? = nil, remoteHost: String? = nil) {
        self.sessionId = sessionId
        self.name = name
        self.cwd = cwd
        self.state = state
        self.status = status
        self.pid = pid
        self.vendor = vendor
        self.lastActiveOverride = lastActiveOverride
        self.titleOverride = titleOverride
        self.promptOverride = promptOverride
        self.contextPctOverride = contextPctOverride
        self.remoteHost = remoteHost
    }

    var id: String { sessionId }
    /// The folder is a worse name than a real one and a far better one than an id: nobody
    /// recognises "81f6c0d5", and everybody recognises the repo they are working in.
    var label: String { name ?? (cwd as NSString?)?.lastPathComponent ?? "session" }
    var project: String { (cwd as NSString?)?.lastPathComponent ?? "—" }
    /// Background sessions report `state`, interactive ones `status`.
    var phase: String { state ?? status ?? "unknown" }
    var isWorking: Bool { phase == "busy" }
}

struct AgentRow: Identifiable {
    let agent: Agent
    var live: LiveState?
    var host: HostTerminal = .unknown
    var lastActive: Date?
    var aiTitle: String?
    var lastPrompt: String?
    var status: SessionStatus?
    var tasks: TaskProgress?
    var died: String?
    /// When this session's turn ended. The store owns the lifetime; the row only plays off it,
    /// so a rebuild mid-animation cannot restart or lose the beat.
    var finishedAt: Date?
    /// The agent's own last sentence, shown while it is thinking rather than calling a tool.
    var narration: String?
    var git: GitInfo?
    var id: String { agent.sessionId }
    /// The main repo for a git checkout (worktrees included), else the directory itself.
    var projectKey: String {
        git?.root ?? ((agent.remoteHost.map { $0 + ":" } ?? "") + (agent.cwd ?? ""))
    }

    /// A session with no reachable host is attached to, not jumped to.
    var isBackground: Bool { agent.pid != nil && !host.canReach }
    /// Every row does something: focus a live tab, open a workspace, or offer the resume
    /// command. Only a session whose vendor has no resume path is truly inert.
    var canJump: Bool { agent.pid != nil || Reopen.command(for: agent) != nil }
    /// True when we can land on the exact tab rather than merely raising the app.
    var precise: Bool { host.isPrecise }

    /// The agent's own description of the session, and only then the generated `mono-17` handle.
    var displayName: String { aiTitle ?? agent.label }
    /// Context pressure — the compaction cliff is at 90%.
    var contextPct: Int? { agent.contextPctOverride ?? status?.contextPct }

    /// Live sessions only: a stopped chat at 95% has nothing left to wind up, so warning about
    /// it is noise on a row nobody can act on. SEAM: a 5-hour quota cap ORs in here and inherits
    /// this gate plus the whole warning UI.
    var contextCapped: Bool {
        agent.pid != nil && (contextPct ?? 0) >= Prefs.contextCapPct
    }
    /// Where this session runs, for the row's context chip.
    var terminal: String { host.name }

    /// A blocked agent's own question outranks any stale tool activity.
    var activity: String? {
        if isWorking { return live?.detail ?? narration }
        if let q = blockedQuestion { return q }
        return nil   // finished work is not current activity
    }
    var blockedQuestion: String? {
        agent.phase == "blocked" ? Blocked.question(for: agent.sessionId) : nil
    }
    /// Tool name is rendered separately so it can read as a link, like the reference UI.
    var tool: String? { live?.tool }

    /// A hook that says the turn ended is exact. The transcript-mtime guess behind
    /// `agent.isWorking` is not: finishing a turn writes to the transcript, so it reported
    /// "busy" for two minutes after every agent went quiet.
    ///
    /// Hook state can also outlive the process that produced it — a session that ends without a
    /// final Stop leaves its last event saying "active" — so a row with no live process is never
    /// working, whatever the spool remembers. Under-reporting beats claiming work that is over.
    var isWorking: Bool {
        if agent.exactState { return agent.isWorking }   // Cursor over ACP never sends a stop hook
        guard agent.pid != nil || agent.remoteHost != nil else { return false }
        // Once hooks report for a session they are the authority, and a working agent emits one
        // every few seconds: a claim this old is a turn that ended without a final Stop, not
        // work still running. Only a session with no hook data at all falls back to the
        // vendor's own guess, which for Claude is the transcript's mtime.
        if let l = live {
            // Hooks bracket a turn exactly: it opens on a prompt or a tool call and closes on
            // Stop or idle_prompt. Nothing in between needs a clock — a long generation can go
            // minutes writing neither a hook event nor a byte of transcript, which is why a
            // 90-second window kept calling working agents idle. The turn is the truth; the
            // process still existing is the only bound it needs, since kill -9 sends no Stop.
            if let open = l.active {
                guard open else { return false }
                // Esc is the one way a turn ends with no hook at all: the tool never returns,
                // so no PostToolUse and no Stop ever arrive, and "the process is alive" kept
                // the row working for hours. Claude writes the interruption into the
                // transcript, and a marker newer than the last event is that turn ending.
                if let cut = Transcript.interrupted(agent), cut > l.at { return false }
                return agent.pid.map(Proc.alive) ?? true
            }
            // Hooks know this session but have not shown a turn boundary yet — a resumed
            // session, or one whose only event so far is a SessionStart. Guessing either way
            // invents a state, so defer to the vendor.
            return agent.isWorking
        }
        // No hook data at all, but hooks are wired in: a working agent reports within
        // seconds, so silence means idle rather than unknown. Remote sessions are exempt —
        // their hooks fire on another machine, so silence here proves nothing.
        if agent.vendor == .claude, agent.remoteHost == nil, HookStream.covering { return false }
        return agent.isWorking
    }

    /// What the agent is actually doing right now, from the tool it last announced. The bar
    /// animates this, so "thinking" and "editing files" no longer look identical.
    var workKind: WorkKind {
        if waiting || dormantBlocked { return .waiting }
        guard isWorking else { return .idle }
        switch tool {
        case "Edit", "Write", "NotebookEdit", "MultiEdit", "str_replace_editor",
             "write_file", "replace":
            return .writing
        case "Bash", "Shell", "run_terminal_cmd", "BashOutput":
            return .running
        case "Read", "Grep", "Glob", "LS", "read_file", "list_dir", "codebase_search",
             "glob", "grep_search", "list_directory", "read_many_files":
            return .reading
        case "WebFetch", "WebSearch", "web_search", "google_web_search", "web_fetch":
            return .searching
        case "Task", "Agent":
            return .delegating
        default:
            // No tool in flight means the model is between calls: thinking.
            return tool == nil ? .thinking : .running
        }
    }
    /// Needs you *right now*: a hook fired inside the live window. This is what earns an alarm.
    // A pending ask from a killed process is moot; without this the badge outlived the CLI.
    var waiting: Bool { (live?.waiting ?? false) && (agent.pid.map(Proc.alive) ?? true) }
    /// A grace period, not a filter: `Blocked.isInteractive` is what keeps a conversation you
    /// are slow to answer from being badged, so this only has to outlast a momentary block.
    static let dormantAfter: TimeInterval = 60

    /// Blocked on a question asked earlier, rather than one that just arrived. The job file
    /// outlives the run that wrote it, so without the liveness check the header counted
    /// sessions that had been dead a fortnight and pointed at rows nobody could find.
    var dormantBlocked: Bool {
        guard blockedQuestion != nil, !Blocked.isInteractive(agent.sessionId),
              !(live?.waiting ?? false), !isWorking,
              agent.pid.map(Proc.alive) ?? (agent.remoteHost != nil)
        else { return false }
        // The name and the comment above always promised this; only the check was missing,
        // which is how the chat you are typing into showed as blocked and led the list.
        guard let seen = lastActive else { return true }
        return Date().timeIntervalSince(seen) > Self.dormantAfter
    }

    /// Work that landed recently reads differently from a session sitting untouched: "idle"
    /// on something that finished a minute ago hides the thing you came back to look at.
    static let completedFor: TimeInterval = 3600

    /// Precedence is the order you would want to be told: a crash outranks a question,
    /// a question outranks work in progress, and "finished" only applies to a row that is
    /// genuinely finished rather than merely between tool calls.
    var mood: Mood {
        if died != nil { return .died }
        if waiting { return .needsYou }
        if isWorking { return .working }
        if dormantBlocked { return .blocked }
        if justCompleted { return .done }
        return .idle
    }

    var justCompleted: Bool {
        guard !isWorking, !waiting, died == nil, !dormantBlocked,
              let seen = lastActive else { return false }
        return Date().timeIntervalSince(seen) <= Self.completedFor
    }

    var ago: String {
        guard let lastActive else { return "" }
        let s = Date().timeIntervalSince(lastActive)
        if s < 45 { return "now" }
        if s < 3600 { return "\(Int(s/60))m" }
        if s < 86400 { return "\(Int(s/3600))h" }
        return "\(Int(s/86400))d"
    }
}

@MainActor
final class AgentStore: ObservableObject {
    @Published private(set) var rows: [AgentRow] = []
    /// False until discovery has completed once, so the empty state can tell "nothing yet" from
    /// "nothing at all".
    @Published private(set) var hasRefreshed = false
    let hooks = HookStream()

    private var timer: Timer?
    private var settle: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()

    var workingCount: Int { rows.filter { $0.isWorking }.count }
    var waitingCount: Int { rows.filter { $0.waiting }.count }
    var blockedCount: Int { rows.filter { $0.dormantBlocked }.count }
    /// Defers to the row's own predicate so the header pill and the row chip cannot disagree.
    var cappedCount: Int {
        Prefs.shared.contextCapWarn ? rows.filter { $0.contextCapped }.count : 0
    }

    func start() {
        hooks.start()
        hooks.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyLive() }
            .store(in: &bag)
        refresh()
        reschedule()
        startWatching()
    }

    /// `claude agents --json` costs ~256ms of CPU per call — a Node process start. Polling it
    /// every 4s burned 6.4% of a core continuously just to keep a list nobody was looking at.
    /// Hooks push state changes and the watcher reports writes, so the timer is only a backstop
    /// for what neither can see — a process exiting without a hook firing. It does not need to be
    /// brisk, and being brisk is expensive: each cycle spawns a Node process to ask Claude Code
    /// for its sessions.
    private static let activeInterval: TimeInterval = 15
    private static let idleInterval: TimeInterval = 180
    private var watcher: SourceWatcher?

    /// Watch what every vendor writes to. Directories that do not exist are skipped, so a machine
    /// without Codex or Cursor installed simply watches fewer trees.
    func startWatching() {
        let home = Home.path
        watcher = SourceWatcher(paths: [
            home + "/.claude/projects", home + "/.claude/jobs",
            home + "/.codex/sessions", home + "/.cursor/chats", home + "/.cursor/acp-sessions",
            home + "/.gemini/tmp", home + "/.local/share/opencode",
        ]) { [weak self] in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        watcher?.start()
    }
    private var panelVisible = false

    /// While the panel is open, rows keep the order they were opened with: re-sorting a live
    /// list under the cursor turns the row you are about to click into a different session.
    /// New sessions still appear — appended, not interleaved.
    private var frozenOrder: [String: Int] = [:]
    /// Last known isWorking per session. Absent means never seen, which seeds without firing —
    /// otherwise every already-idle session flashes "finished" on launch.
    private var knownWorking: [String: Bool] = [:]
    private var finishStamps: [String: Date] = [:]
    private static let finishFor: TimeInterval = 2.2

    private func noteFinishes(_ rows: inout [AgentRow]) {
        let now = Date()
        finishStamps = finishStamps.filter { now.timeIntervalSince($0.value) < Self.finishFor }
        var live: Set<String> = []
        for i in rows.indices {
            let id = rows[i].agent.sessionId
            live.insert(id)
            let working = rows[i].isWorking
            // A row that died did not finish, it stopped — no reward for a crash. And a finish
            // needs the hook that reports one: without `live`, "not working" can just as easily
            // mean the hook state aged out mid-turn, which beat for a turn still running.
            if knownWorking[id] == true, !working, rows[i].died == nil, rows[i].live != nil {
                finishStamps[id] = now
            }
            // Resuming inside the window would otherwise leave finish chrome on a live row.
            if working { finishStamps.removeValue(forKey: id) }
            knownWorking[id] = working
            rows[i].finishedAt = finishStamps[id]
        }
        knownWorking = knownWorking.filter { live.contains($0.key) }
    }

    /// Take the freeze from the first sorted result after the panel opens.
    private func freezeOrderIfNeeded() {
        guard panelVisible, frozenOrder.isEmpty else { return }
        frozenOrder = Dictionary(uniqueKeysWithValues:
            rows.enumerated().map { ($0.element.agent.sessionId, $0.offset) })
    }

    /// Needs-you outranks working outranks idle. State places a row; recency and the freeze
    /// only ever order rows within the same state, so a working agent can never sit under an
    /// idle one no matter what the timestamps or the opening order say.
    nonisolated static func tier(_ r: AgentRow) -> Int {
        if r.waiting || r.died != nil { return 0 }
        // A live session blocked on an earlier question still needs an answer, so it belongs
        // above working rows: the header counts it, and the count has to lead somewhere.
        if r.dormantBlocked { return 1 }
        return r.isWorking ? 2 : 3
    }

    private func applyOrder(_ rows: [AgentRow]) -> [AgentRow] {
        // tier() reads Blocked; refresh once up front so the comparator sees a fixed snapshot
        // rather than one that can expire between two comparisons of the same sort.
        Blocked.refresh()
        let frozen = panelVisible && !frozenOrder.isEmpty
        return rows.sorted { a, b in
            let (ta, tb) = (Self.tier(a), Self.tier(b))
            if ta != tb { return ta < tb }
            // Within a tier the open panel keeps its order, so rows never shuffle under the
            // cursor; crossing tiers is a real state change, which is exactly when a move
            // carries information.
            if frozen {
                let fa = frozenOrder[a.agent.sessionId] ?? Int.max
                let fb = frozenOrder[b.agent.sessionId] ?? Int.max
                if fa != fb { return fa < fb }
            }
            return (a.lastActive ?? .distantPast) > (b.lastActive ?? .distantPast)
        }
    }

    func setPanelVisible(_ visible: Bool) {
        guard visible != panelVisible else { return }
        panelVisible = visible
        if visible {
            // Freeze on what the refresh below returns, not on rows that idled for up to
            // idleInterval: pinning a stale snapshot kept whichever session led three minutes
            // ago at the top for as long as the panel stayed open.
            frozenOrder = [:]
            refresh(); refreshCosts()   // current state at once, money lazily
        } else {
            frozenOrder = [:]
        }
        reschedule()
    }

    /// The month's cost table. The first scan reads every transcript touched this month (~4s of
    /// CPU), so it runs off-main, at most once a minute, and only while someone is looking.
    @Published var costTable: Costs.Table = [:]
    /// An empty table and one nobody has built yet are the same value. The first scan takes
    /// ~60s on a large ~/.claude/projects, and for that minute the panel read "$0.00".
    @Published private(set) var costsScanned = false

    /// Which agent the header is reporting on. nil means "follow whoever I use most", which is
    /// the right default and the answer most people would never change.
    @Published var selectedVendor: Vendor?

    /// Agents actually present, most-used first.
    var vendorsPresent: [Vendor] {
        var counts: [Vendor: Int] = [:]
        for r in rows { counts[r.agent.vendor, default: 0] += 1 }
        let order = counts.sorted { $0.value > $1.value }.map(\.key)
        if !order.isEmpty { return order }
        // No rows yet, or none in window. Naming Claude anyway told a Codex-only user they had
        // an agent they have never installed; ask the sources which of them are actually here.
        let installed = sources.compactMap { $0.isAvailable ? $0.vendor : nil }
        return installed.isEmpty ? [.claude] : installed
    }

    var effectiveVendor: Vendor { selectedVendor ?? vendorsPresent.first ?? .claude }

    func cycleVendor() {
        let list = vendorsPresent
        guard list.count > 1 else { return }
        let i = list.firstIndex(of: effectiveVendor) ?? 0
        selectedVendor = list[(i + 1) % list.count]
    }
    private var costsAt = Date.distantPast

    /// Also refreshed while nothing is running, because that is when the resting bar reports
    /// consumption. The first scan reads a month of transcripts; every later one is served from
    /// the per-file mtime cache, so a slow cadence costs almost nothing.
    func refreshCosts(minInterval: TimeInterval = 60) {
        guard Date().timeIntervalSince(costsAt) > minInterval else { return }
        costsAt = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let began = Date()
            let t = Costs.scan()
            let today = Costs.today(t)
            Diagnostics.log(String(format: "costs: %@ %.2fs $%.2f %d tok across %d model(s)",
                                   Costs.day(of: Date()), Date().timeIntervalSince(began),
                                   today.values.reduce(0) { $0 + $1.cost },
                                   today.values.reduce(0) { $0 + $1.input + $1.output
                                                              + $1.cacheRead + $1.cacheWrite },
                                   today.count))
            Task { @MainActor [weak self] in self?.costTable = t; self?.costsScanned = true }
        }
    }

    private func reschedule() {
        timer?.invalidate()
        let interval = panelVisible ? Self.activeInterval : Self.idleInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }

    /// Every vendor present on the machine. Absent tools cost nothing — `isAvailable` is a
    /// file check — so this list can grow without a settings switch.
    private let sources: [AgentSource] = [ClaudeSource(), CodexSource(), CursorSource(),
                                          GeminiSource(), OpenCodeSource(), RemoteSource()]

    /// Discovery mutates each vendor's static caches, so exactly one may be in flight. This also
    /// stops polls from stacking up behind a slow one — the shape that made a single wedged
    /// syscall freeze every later refresh.
    private var refreshing = false

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        // Snapshot the sources on the main actor; the discovery work itself is off it.
        let sources = self.sources
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let started = Date()
            let perSource = sources.filter(\.isAvailable).map { src -> (Vendor, [Agent], Double) in
                let t = Date()
                let found = src.discover()
                return (src.vendor, found, Date().timeIntervalSince(t))
            }
            let found = perSource.flatMap { $0.1 }
            Diagnostics.log("refresh: \(found.count) sessions in "
                + String(format: "%.2fs", Date().timeIntervalSince(started))
                + " [" + perSource.map {
                    String(format: "%@ %d/%.2fs", $0.0.rawValue, $0.1.count, $0.2)
                  }.joined(separator: ", ") + "] "
                + Shell.spawnsSinceLastCheck())
            Task { @MainActor [weak self] in
                self?.hasRefreshed = true
                // Cleared by rebuild once the rows are published: releasing it here let the next
                // refresh overtake a slow rebuild and publish an older set over a newer one.
                self?.rebuild(found)
            }
        }
    }

    /// Resolving Warp URLs shells out per agent, so it happens off the main actor.
    private func rebuild(_ agents: [Agent]) {
        // Read on the actor, before the work goes off it.
        let fromHooks = hooks.pids
        DispatchQueue.global(qos: .utility).async {
            // One ps call for every pid we have not seen, instead of two per agent per cycle.
            let pids = agents.compactMap(\.pid)
            ProcEnv.prime(pids: pids)
            // Every per-process and per-session cache is bounded to what is currently live.
            // Without this they grow for the life of the app — invisible in a 60-second
            // benchmark, and a real leak over a day of agents starting and stopping.
            let alive = Set(pids)
            ProcEnv.retain(alive)
            Cwd.retain(alive)
            let ids = Set(agents.map(\.sessionId))
            Transcript.retain(ids)
            Titles.retain(ids)
            Narration.retain(ids)
            ToolCalls.retain(ids)      // parsed calls outlive the row that asked for them
            Console.retain(ids)
            Git.retain(Set(agents.compactMap(\.cwd)))
            // A session started without `--resume` carries its id nowhere in argv, so discovery
            // cannot bind it. Its own hooks can: they report the process that ran them.
            let comms = Proc.all()
            let agents = agents.map { a -> Agent in
                // Existence alone is not identity: pids get reused, and binding a session to
                // whatever now wears the number pointed jumps at innocent processes.
                guard a.pid == nil, let p = fromHooks[a.sessionId],
                      Proc.matches(pid: p, comm: comms[Int32(p)], names: Proc.agentNames)
                else { return a }
                var b = a
                b.pid = p
                return b
            }
            // Last resort for a session neither argv, cwd, nor a live hook could bind — the bare
            // shared-directory sessions that a relaunch orphans. Same liveness+comm guard.
            let authoritative = ClaudeAgents.pids(needed: agents.contains {
                $0.pid == nil && $0.vendor == .claude && $0.remoteHost == nil })
            let bound = agents.map { a -> Agent in
                guard a.pid == nil, a.vendor == .claude, let p = authoritative[a.sessionId],
                      Proc.matches(pid: p, comm: comms[Int32(p)], names: Proc.agentNames)
                else { return a }
                var b = a
                b.pid = p
                return b
            }
            let mono = MonoCode.sessionIDs()
            let resolved: [(Agent, String?, Date?, HostTerminal, GitInfo?)] = bound.map { a in
                (a, a.pid.flatMap { WarpJump.focusURL(pid: $0) },
                 a.lastActiveOverride ?? Transcript.lastActive(a),
                 // MonoCode stops idle agents; its tab is still where the session lives.
                 mono.contains(a.sessionId) ? MonoCode.host
                     : a.pid.map { HostTerminal.resolve(pid: $0) } ?? .unknown,
                 a.remoteHost == nil ? a.cwd.flatMap(Git.info(cwd:)) : nil)   // a remote cwd is not on this disk
            }
            Task { @MainActor in
                let now = Date()
                var built = resolved
                    .filter { agent, _, lastActive, _, _ in
                        // The explain button runs a throwaway agent of its own. Whichever CLI
                        // answers, its session must never become a row: nobody started it.
                        if let c = agent.cwd, Explain.isOwn(c) { return false }
                        if agent.isWorking { return true }
                        // A blocked agent is waiting on a human. Hiding it for being old is how
                        // two real work items sat unanswered for months.
                        if agent.phase == "blocked" { return true }
                        // A local directory that no longer exists cannot be opened or
                        // resumed, so the row is a dead end. CursorSource already refuses
                        // these; scratch directories are the common case.
                        if agent.remoteHost == nil, let c = agent.cwd, !c.isEmpty,
                           !FileManager.default.fileExists(atPath: c) { return false }
                        guard let lastActive else { return false }
                        return now.timeIntervalSince(lastActive) <= Self.maxAge
                    }
                    .map { AgentRow(agent: $0.0,
                                    live: self.hooks.live[$0.0.sessionId].flatMap {
                                        $0.inTool || Date().timeIntervalSince($0.at) < Self.liveWindow
                                            ? $0 : nil },
                                    host: $0.3, lastActive: $0.2,
                                    aiTitle: $0.0.titleOverride
                                        ?? Titles.title(for: $0.0.sessionId, cwd: $0.0.cwd),
                                    lastPrompt: $0.0.promptOverride
                                        ?? Titles.lastPrompt(for: $0.0.sessionId, cwd: $0.0.cwd),
                                    status: SessionStatuses.get($0.0.sessionId),
                                    tasks: Tasks.progress(for: $0.0.sessionId),
                                    died: self.hooks.failures[$0.0.sessionId],
                                    // Only for rows with nothing in flight: one cached tail
                                    // read, and only when there is a gap worth filling.
                                    narration: (self.hooks.live[$0.0.sessionId]?.tool == nil
                                                && $0.0.isWorking)
                                        ? Narration.line(session: $0.0.sessionId, cwd: $0.0.cwd)
                                        : nil,
                                    git: $0.4) }
                // Recency by default; frozen to the opening order while the panel is visible.
                self.noteFinishes(&built)
                self.rows = self.applyOrder(built)
                self.freezeOrderIfNeeded()
                self.refreshing = false
                // Nothing announces the end of an ACP turn: look again once its write window has lapsed.
                self.settle?.cancel()
                if self.rows.contains(where: { $0.agent.exactState && $0.agent.isWorking }) {
                    self.settle = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(9))
                        if !Task.isCancelled { self?.refresh() }
                    }
                }
                self.hooks.prune(before: Date().addingTimeInterval(-3600))
                if self.workingCount == 0 { self.refreshCosts(minInterval: 300) }
                Self.publishManifest(self.rows)
            }
        }
    }

    /// What the panel is currently showing, on disk, so it can be checked without a human
    /// reading the screen — the only way to assert that no row is placeholder or stale data.
    private static func publishManifest(_ rows: [AgentRow]) {
        let items = rows.map { r -> [String: Any] in
            ["sessionId": r.agent.sessionId, "vendor": r.agent.vendor.rawValue,
             "title": r.displayName, "cwd": r.agent.cwd ?? "",
             "lastActive": r.lastActive.map { ISO8601DateFormatter().string(from: $0) } ?? "",
             "blocked": r.dormantBlocked, "working": r.isWorking, "waiting": r.waiting,
             "context": r.contextPct ?? -1, "remote": r.agent.remoteHost ?? "",
             "pid": r.agent.pid ?? -1, "git": r.git?.chip ?? "",
             // The working->idle edge, so a completion beat can be asserted off disk instead of
             // by watching the screen.
             "finished": r.finishedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "",
             // Where the row would jump to, and the exact handle it aims at — the terminal it
             // resolved (Warp / iTerm2 / Terminal / …), whether the jump is precise, and why not.
             "host": r.host.name, "target": r.host.target ?? "",
             "precise": r.host.isPrecise, "caveat": r.host.caveat ?? ""]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items) else { return }
        // Row titles are the user's own prompts and /tmp is world-readable, so the file is
        // created private and then moved into place: writing first and tightening after left a
        // window in which anyone could read it.
        let path = "/tmp/agentisland.rows.json"
        let tmp = path + ".new"
        let fm = FileManager.default
        fm.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600])
        _ = try? fm.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: tmp))
    }

    /// Hook state older than this is history, not "now" — without an expiry a single stale
    /// event pins a dormant session to the top of the list forever.
    private static let liveWindow: TimeInterval = 180
    /// Sessions untouched for longer than this are history. Resuming one updates its transcript,
    /// so it reappears on its own — no need to carry a permanently growing list.
    private static let maxAge: TimeInterval = 10 * 24 * 3600

    private func applyLive() {
        let now = Date()
        var next = rows.map { row -> AgentRow in
            var r = row
            if let l = hooks.live[row.agent.sessionId],
               l.inTool || now.timeIntervalSince(l.at) < Self.liveWindow {
                r.live = l
                if l.at > (r.lastActive ?? .distantPast) { r.lastActive = l.at }
            } else {
                r.live = nil
            }
            return r
        }
        // Stop arrives here, not on the 15s rebuild — the beat has to land on the hook.
        noteFinishes(&next)
        rows = applyOrder(next)
    }

    /// The name a human recognises, resolved the same way everywhere: a renamed Warp tab, then
    /// Claude's own title for the session, and only then the generated handle.
    /// A name we would actually say out loud, or nil. The raw id is machinery: announcing
    /// "81f6c0d5 finished" tells a person nothing and looks like a bug, because it is one.
    func name(for sessionId: String) -> String? {
        if let row = rows.first(where: { $0.agent.sessionId == sessionId }) { return row.displayName }
        if let t = Titles.title(for: sessionId, cwd: nil), !t.isEmpty { return t }
        return nil
    }

    /// Given a row, does something better than jumping exist? Returns true if it handled it.
    var onRowActivate: ((AgentRow) -> Bool)?
    /// Told of every jump, whatever it lands on: going to a session ends its reminders.
    var onJumped: ((String) -> Void)?

    /// Land in the session's terminal, skipping the "answer it here instead" shortcut — the
    /// point of this one is to leave the notch.
    func jumpToTerminal(_ row: AgentRow) {
        onJumped?(row.agent.sessionId)
        if row.host.jump() { Diagnostics.log("jump -> focused \(row.host.name)"); return }
        jump(row)
    }

    func jump(_ row: AgentRow) {
        // One line per click: which row, what it resolved to, which branch fires. This outage
        // was undiagnosable from the outside — "opens Terminal sometimes" names no branch.
        onJumped?(row.agent.sessionId)
        Diagnostics.log("jump \(String(row.agent.sessionId.prefix(8))) pid=\(row.agent.pid.map(String.init) ?? "nil") host=\(row.host.name)")
        if onRowActivate?(row) == true { return }
        // Whatever host it runs in — Warp, iTerm2, Terminal, an IDE — try that first.
        if row.host.jump() { Diagnostics.log("jump -> focused \(row.host.name)"); return }
        // Could not land precisely: hand over the working directory rather than guessing.
        if case .degraded = row.host, let cwd = row.agent.cwd {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cwd, forType: .string)
            onBackgroundAttach?("\(row.displayName) — path copied, session not resolvable")
            return
        }
        // A live session we could not focus: hand over its command, never open a second terminal.
        Diagnostics.log("jump -> host.jump() failed for \(row.host.name)")
        guard row.agent.pid == nil else {
            guard let cmd = Reopen.command(for: row.agent) else {
                onBackgroundAttach?("\(row.displayName) — \(row.host.name) cannot be focused")
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            onBackgroundAttach?("\(row.displayName) — \(row.host.name) could not be focused, command copied")
            return
        }
        // Closed session: reopen it where it used to live. Which terminal is a setting — a Warp
        // user resumes in Warp, not the macOS default Terminal.
        Diagnostics.log("jump -> closed session, reopening in \(Prefs.shared.reopenIn.label)")
        let announce: (String) -> Void = { [weak self] in self?.onBackgroundAttach?($0) }
        if !Reopen.run(row.agent, in: row.agent.cwd, note: announce) {
            onBackgroundAttach?("\(row.displayName) — no resume path for this session")
        }
    }

    /// Announced by the island so the user knows a command is waiting on the clipboard.
    var onBackgroundAttach: ((String) -> Void)?
    /// Set by the island: open the console for a session from a row.
    var onOpenConsole: ((String) -> Void)?
}

enum Transcript {
    /// When the session last actually *said* something.
    ///
    /// mtime is the wrong signal: a long-dead session whose `claude` process is still alive gets
    /// its transcript touched without any new content, so a 25-day-old conversation reported
    /// minutes. The last entry's own timestamp cannot be faked that way.
    private static var activeCache: [String: (mtime: Date, value: Scan)] = [:]

    /// What one read of the tail can answer. Both facts come off the same bytes, so the second
    /// question costs nothing once the first has been asked.
    struct Scan {
        var last: Date?
        /// When the turn was last cut short with Esc. Claude writes the interruption into the
        /// transcript and fires no further hook, so this is the only record that it ended.
        var interrupted: Date?
    }
    /// The refresh walks these on .utility while the console reads them on .userInitiated.
    private static let lock = NSLock()

    /// Drop entries for sessions that are no longer listed.
    static func retain(_ ids: Set<String>) {
        lock.lock()
        activeCache = activeCache.filter { ids.contains($0.key) }
        pathCache = pathCache.filter { ids.contains($0.key) }
        lock.unlock()
    }

    static func lastActive(_ a: Agent) -> Date? { scan(a)?.last }

    /// When the user last pressed Esc. Nil if they have not, or if this is not a Claude session.
    static func interrupted(_ a: Agent) -> Date? { scan(a)?.interrupted }

    private static func scan(_ a: Agent) -> Scan? {
        guard let path = path(for: a) else { return nil }
        // The expensive part is tail+grep. If the file has not changed since we last looked,
        // neither has the answer — this was three process spawns per agent per refresh.
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]
                     as? Date) ?? .distantPast
        lock.lock(); let cached = activeCache[a.sessionId]; lock.unlock()
        if let hit = cached, hit.mtime == mtime { return hit.value }
        let text = Tail.read(path: path, bytes: 32768)
        var out = Scan(last: stamp(Tail.lastValue(of: "timestamp", in: text)) ?? mtime)
        // Both wordings Claude writes: bare, and "for tool use" when a tool was in flight. The
        // stamp is later on the SAME line, so the search is bounded to it — the rest of the
        // tail is full of newer timestamps belonging to entries that are not this one.
        if let cut = text.range(of: "[Request interrupted by user", options: .backwards) {
            // The whole entry, not just the half after the marker: the stamp sits after the
            // message in a real transcript and before it in a hand-written one, and a search
            // bounded to one side silently found nothing on the other.
            let head = text[..<cut.lowerBound].lastIndex(where: \.isNewline)
                .map(text.index(after:)) ?? text.startIndex
            let tail = text[cut.upperBound...].firstIndex(where: \.isNewline) ?? text.endIndex
            out.interrupted = stamp(Tail.lastValue(of: "timestamp", in: String(text[head..<tail])))
        }
        store(a.sessionId, mtime, out)
        return out
    }

    private static func stamp(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: s)
    }

    private static func store(_ id: String, _ mtime: Date, _ value: Scan) {
        lock.lock(); activeCache[id] = (mtime, value); lock.unlock()
    }

    private static func cachePath(_ id: String, _ path: String) {
        lock.lock(); pathCache[id] = path; lock.unlock()
    }

    /// A transcript never moves, so the answer — including "there isn't one" — is resolved once.
    /// The fallback used to shell out per session per refresh, which at a hundred agents is a
    /// hundred process spawns every cycle for a path that cannot have changed.
    private static var pathCache: [String: String] = [:]

    static func path(for a: Agent) -> String? { path(sessionId: a.sessionId, cwd: a.cwd) }

    static func path(sessionId: String, cwd: String?) -> String? {
        // The id is interpolated into a path. Real ones are UUIDs; anything else is either a
        // bug or a traversal, and every transcript read in the app comes through here.
        guard Approvals.validID(sessionId) else { return nil }
        lock.lock(); let hit = pathCache[sessionId]; lock.unlock()
        if let hit { return hit.isEmpty ? nil : hit }
        let fm = FileManager.default
        let projects = Home.path + "/.claude/projects"
        if let cwd {
            let slug = cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { $0.append($1) }
            let p = "\(projects)/\(slug)/\(sessionId).jsonl"
            if fm.fileExists(atPath: p) { cachePath(sessionId, p); return p }
        }
        // Scanning the project directories costs stats, not processes.
        for dir in (try? fm.contentsOfDirectory(atPath: projects)) ?? [] {
            let p = "\(projects)/\(dir)/\(sessionId).jsonl"
            if fm.fileExists(atPath: p) { cachePath(sessionId, p); return p }
        }
        cachePath(sessionId, "")
        return nil
    }
}
