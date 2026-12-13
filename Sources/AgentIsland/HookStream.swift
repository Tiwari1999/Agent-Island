import Combine
import Foundation

/// A permission request waiting on the user. The hook is blocked until this is answered.
struct Plan: Equatable {
    let markdown: String
}

struct Approval: Identifiable, Equatable {
    let id: String            // ap_request_id the hook is polling for
    let session: String
    let tool: String
    let detail: String
    let deadline: Date        // hook gives up at this point; drop the card with it
    var plan: String?         // full Markdown when the ask is ExitPlanMode
    var cwd: String?          // where the session runs, for reading its transcript
    var fullInput: String?    // the complete ask, untruncated — a heredoc is unreviewable at one line
    var rule: AlwaysRule?     // what "Always allow" would save; nil means the card offers no such thing
    var callKey = ""          // tool + full input — pairs a PermissionRequest with the PreToolUse before it
    /// From the PreToolUse that preceded this ask; PostToolUse settles by this, not by callKey.
    var toolUseID: String? = nil
    /// Its hook (`ap-<pid>-<ts>`) has exited: Esc in the terminal kills it, and so does its timeout.
    var abandoned: Bool { Int(id.split(separator: "-").dropFirst().first ?? "").map { !Proc.alive($0) } ?? false }
}

/// A multiple-choice question waiting on one click.
/// One choice, with the reasoning that came with it. Every option in every real ask carries a
/// description, and 43% carry a preview; a label alone is a word with no argument behind it.
struct QuestionOption: Equatable, Identifiable {
    let label: String
    let detail: String
    let preview: String
    var id: String { label }
}

/// One question of an ask. An ask can carry up to four.
struct QuestionItem: Equatable, Identifiable {
    let header: String
    let text: String
    let multi: Bool
    let options: [QuestionOption]
    var id: String { text }

    var hasPreview: Bool { options.contains { !$0.preview.isEmpty } }

    /// What the card needs to draw this question, so the window is sized by its content rather
    /// than by a constant. A fixed 98pt truncated a 444-character question to two lines.
    func cardHeight(width: CGFloat) -> CGFloat {
        func lines(_ text: String, perLine: Int, cap: Int = 99) -> Int {
            max(1, min(cap, Int(ceil(Double(text.count) / Double(perLine)))))
        }
        let body = width - (hasPreview ? 262 : 32)
        let cols = max(28, Int(body / 6.6))
        var h: CGFloat = 24 + 20                                   // header + vertical padding
        h += CGFloat(lines(text, perLine: cols)) * 17              // the question, wrapped
        for o in options.prefix(4) {
            h += 15                                                // label
            if !o.detail.isEmpty { h += CGFloat(lines(o.detail, perLine: cols, cap: 3)) * 13 }
            h += 17                                                // option padding + gap
        }
        if multi { h += 30 }
        h += 32                                                    // the free-text row
        // The footer carries "submit", and a card sized without it clips the one control that
        // sends the answer — the question then looks unanswerable from the notch. A capsule
        // button is 24pt at Type.body, and the card's VStack puts 8pt above it.
        h += 32                                                    // the submit/answer-in-chat row
        let preview = hasPreview
            ? CGFloat(options.map { $0.preview.split(whereSeparator: \.isNewline).count }.max() ?? 0) * 13 + 44
            : 0
        return max(h, preview) + 8
    }
}

struct Question: Identifiable, Equatable {
    let id: String
    let session: String
    let items: [QuestionItem]
    let deadline: Date
    /// How long the hook keeps reading with no interaction. It scales with how much there is
    /// to read, so the island takes the hook's number instead of holding a constant that ran
    /// out while the reader was still on the second of five options.
    var grace: TimeInterval = 60
    /// Where it was asked. A card that cannot name its session leaves you answering blind.
    var cwd: String?
    var project: String? { (cwd as NSString?)?.lastPathComponent }

    /// The hook waiting on this answer, from `aq-<pid>-<ts>`.
    var hookPid: Int? {
        let parts = id.split(separator: "-")
        return parts.count >= 3 ? Int(parts[1]) : nil
    }
    /// Nobody is listening any more — the turn was interrupted or the hook was killed. The
    /// card is stale however much of its window is left, and a five-minute window makes a
    /// lingering dead card far more obvious than a one-minute one did.
    var abandoned: Bool { hookPid.map { !Proc.alive($0) } ?? false }
}

/// One agent's most recent hook-reported activity.
struct LiveState {
    var tool: String?
    var detail: String?
    var waiting = false
    var at = Date()
    /// The last few tool calls, newest last — an approval reads differently on a third retry.
    var trail: [String] = []
    /// Whether the agent is mid-turn: true from a prompt or a tool call, false from Stop or
    /// idle_prompt, and nil until one of those is seen. The third state matters — defaulting
    /// to false makes a session whose only event was a SessionStart look finished, and
    /// defaulting to true makes a login notification look like work. Neither is a claim we
    /// have earned, so an unopened turn falls back to the vendor's own state.
    var active: Bool?
    /// A PreToolUse with no PostToolUse yet: the tool is still executing, however long it
    /// takes, and neither hooks nor the transcript will say anything more until it returns.
    var inTool = false
}

/// Tails the hook spool. Hooks append one JSON line per event; the file is the whole IPC.
final class HookStream: ObservableObject {
    static let spool = "/tmp/agentisland-events.jsonl"
    private static let replayBytes: UInt64 = 1 << 20
    /// Hooks are wired in, so silence from a session means idle, not unknown.
    static private(set) var covering = false

    @Published private(set) var live: [String: LiveState] = [:]
    /// Sessions that DIED rather than finished — a rate-limited run currently looks identical
    /// to a completed one, which is how a stalled fleet goes unnoticed.
    @Published private(set) var failures: [String: String] = [:]
    /// Questions still awaiting an answer, by session. The card is transient; the block is not,
    /// so a card that timed out on screen can be reopened from its row.
    @Published private(set) var pendingQuestions: [String: Question] = [:]
    func clearQuestion(_ id: String) {
        pendingQuestions = pendingQuestions.filter { $0.value.id != id }
    }

    /// The last plan each session proposed, kept after approval so it can be re-read.
    @Published private(set) var plans: [String: Plan] = [:]
    /// (sessionId, message, needsInput) — fires once per attention-worthy transition.
    var onAttention: ((String, String, Bool) -> Void)?
    /// A tool is blocked waiting for the user to allow or deny it.
    var onApproval: ((Approval) -> Void)?
    /// An ask answered outside the island: the approval id, or its tool_use_id.
    var onSettled: ((String) -> Void)?
    /// An agent asked a multiple-choice question and is blocked on the answer.
    var onQuestion: ((Question) -> Void)?
    private var source: DispatchSourceFileSystemObject?
    /// Owned by the drain queue alone; never touched from the main thread.
    private var carried: [String: LiveState] = [:]
    /// Latest PreToolUse tool_use_id per (session, callKey). No agent_id: PermissionRequest has none to match it with.
    private var preToolIDs: [String: String] = [:]

    /// session id -> the agent process that ran the hook. This is the only exact way to bind a
    /// session started without `--resume`, whose id appears nowhere in its own argv.
    @Published private(set) var pids: [String: Int] = [:]
    private var resolvedPPID: [String: Int] = [:]
    private var handle: FileHandle?
    private var offset: UInt64 = 0
    /// Bytes read but not yet ending in a newline. Hooks append while we read, so a chunk
    /// routinely stops mid-line; consuming it would drop that event for good.
    private var pending = Data()
    /// Sole owner of handle/offset/carried: start-replay, tail drains and delete-recovery all
    /// ran on different queues before, which was a use-after-close waiting for its moment.
    private let spoolQueue = DispatchQueue(label: "agentisland.spool", qos: .utility)

    func start() {
        Self.covering = Setup.hooksInstalled()
        spoolQueue.async { self.open() }
    }

    /// Hooks only ever append, and nothing ever shortened the file: it reached 78 MB here, a
    /// plaintext record of every prompt and tool payload that passed through. Rotate at a size
    /// that still comfortably holds the 1 MB replay window.
    private static let maxSpoolBytes = 4 * 1024 * 1024

    /// Rename, do not truncate. Hooks hold no handle between writes so they recreate the file,
    /// and the tailer already reopens on `.rename` — truncating in place would instead leave
    /// its offset past a now-shorter file, and it would read nothing until the next restart.
    private func rotateIfLarge() {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: Self.spool))?[.size] as? Int,
              size > Self.maxSpoolBytes else { return }
        let previous = Self.spool + ".1"
        try? fm.removeItem(atPath: previous)
        try? fm.moveItem(atPath: Self.spool, toPath: previous)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: previous)
        // A half-line carried from the file that just went away can never be completed, and
        // keeping it glues it onto the first line of the new spool — one corrupt event per
        // rotation, which is every 4 MB rather than never.
        pending = Data()
    }

    private func open() {
        rotateIfLarge()
        if !FileManager.default.fileExists(atPath: Self.spool) {
            // Tool payloads and prompts pass through here; /tmp is shared, so do not let the
            // default mode publish them to every account on the machine.
            FileManager.default.createFile(atPath: Self.spool, contents: nil,
                                           attributes: [.posixPermissions: 0o600])
        }
        // An upgrade inherits whatever mode the old build left behind, so tighten every time
        // rather than only at creation.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.spool)
        guard let h = FileHandle(forReadingAtPath: Self.spool) else { return }
        handle = h
        // Replay the recent spool instead of starting blind: seeking to the end forgot every
        // pid binding and Stop on restart, so idle sessions fell back to the mtime guess and
        // showed as running until their next real event.
        let end = (try? h.seekToEnd()) ?? 0
        offset = end > Self.replayBytes ? end - Self.replayBytes : 0
        drain(replay: true)

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: h.fileDescriptor, eventMask: [.extend, .write, .delete, .rename],
            queue: spoolQueue)
        src.setCancelHandler { try? h.close() }
        src.setEventHandler { [weak self] in
            guard let self else { return }
            // If the spool is deleted or replaced, hooks recreate it as a new inode; keep
            // watching the old fd and no event would ever arrive again. Reopen instead.
            if self.source?.data.contains(.delete) == true
                || self.source?.data.contains(.rename) == true {
                self.source?.cancel(); self.source = nil
                self.handle = nil
                self.offset = 0
                self.open()
            } else {
                self.drain()
                // open() alone would only ever rotate at launch, and this app is meant to run
                // for weeks. Checking after a drain costs one stat per batch.
                if self.offset > UInt64(Self.maxSpoolBytes) {
                    self.rotateIfLarge()
                }
            }
        }
        src.resume()
        source = src
    }

    private func drain(replay: Bool = false) {
        guard let h = handle else { return }
        h.seek(toFileOffset: offset)
        let data = h.readDataToEndOfFile()
        guard !data.isEmpty else { return }
        offset = h.offsetInFile
        // Consume whole lines only. A hook appending while this read is in flight leaves a
        // partial line at the end — and a partial line is also a partial UTF-8 sequence, so
        // decoding the chunk as a whole would fail and take every complete event with it.
        // This cost a question: it reached the spool and never reached the notch.
        var chunk = pending + data
        pending = Data()
        if let end = chunk.lastIndex(of: 0x0A) {
            pending = chunk.suffix(from: chunk.index(after: end))
            chunk = chunk.prefix(through: end)
        } else {
            // No newline anywhere: hold it all and wait for the rest rather than guessing.
            pending = chunk
            return
        }
        // A spool that is never newline-terminated must not grow without bound.
        if pending.count > 1 << 20 { pending = Data() }
        // Decode per line, not per chunk. Hooks append payloads larger than PIPE_BUF, so two
        // concurrent appends can tear one multi-byte character — and a whole-chunk decode then
        // discarded every complete event beside it, permanently. Observed: 3 torn lines in 2708,
        // taking their whole batch with them. A torn line is dropped alone; the rest are parsed.
        let text = chunk.split(separator: 0x0A, omittingEmptySubsequences: true)
            .compactMap { String(data: $0, encoding: .utf8) }
            .joined(separator: "\n")
        if text.isEmpty { return }

        var updates: [String: LiveState] = [:]
        var planUpdates: [String: Plan] = [:]
        var pidUpdates: [String: Int] = [:]
        var attention: [(String, String, Bool)] = []
        var approvals: [Approval] = []
        var questions: [Question] = []
        var fails: [String: String] = [:]
        var revived: Set<String> = []
        var answered: Set<String> = []
        // Asks settled outside the island, oldest first: an approval id or a tool_use_id.
        var settled: [String] = []
        for line in text.split(separator: "\n") {
            guard let d = line.data(using: .utf8),
                  var obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
            else { continue }

            let stamp = (obj["ai_ts"] as? NSNumber).map {
                Date(timeIntervalSince1970: $0.doubleValue) }

            // Hook exited (Esc, timeout, or answered elsewhere) — drop that card by id.
            if let wid = obj["ap_withdrawn"] as? String, Approvals.validID(wid) {
                approvals.removeAll { $0.id == wid }
                settled.append(wid)
                continue
            }

            if let qid = obj["ap_question_id"] as? String, Approvals.validID(qid),
               let raw = obj["items"] as? [[String: Any]], !raw.isEmpty {
                let items: [QuestionItem] = raw.compactMap { r in
                    let opts = (r["options"] as? [[String: Any]] ?? []).compactMap { o -> QuestionOption? in
                        guard let l = o["label"] as? String, !l.isEmpty else { return nil }
                        return QuestionOption(label: l,
                                              detail: o["description"] as? String ?? "",
                                              preview: o["preview"] as? String ?? "")
                    }
                    guard !opts.isEmpty else { return nil }
                    return QuestionItem(header: r["header"] as? String ?? "",
                                        text: r["question"] as? String ?? "",
                                        multi: r["multi"] as? Bool ?? false,
                                        options: opts)
                }
                guard items.count == raw.count else { continue }
                questions.append(Question(
                    id: qid,
                    session: obj["session_id"] as? String ?? "",
                    items: items,
                    // The hook says how long it will wait; guessing meant the island both
                    // withdrew the answer button early and offered it after nobody was left.
                    deadline: (obj["expires_at"] as? NSNumber).map {
                        Date(timeIntervalSince1970: $0.doubleValue)
                    } ?? Date().addingTimeInterval(45),
                    grace: (obj["grace_seconds"] as? NSNumber)?.doubleValue ?? 60,
                    cwd: obj["cwd"] as? String))
                // Paired with "on screen" in Island.ask: between them, a question that never
                // reaches the notch says which half lost it.
                Diagnostics.log("question \(qid): parsed from the spool")
                continue
            }

            // The explain button runs its own throwaway `claude -p`, whose lifecycle events
            // would otherwise read as a session nobody started. Matched on the decoded cwd, not
            // on the raw line: a tool payload that merely mentions the path is a real event.
            if let payload = obj["payload"] as? [String: Any],
               (payload["cwd"] as? String).map(Explain.isOwn) ?? false { continue }
            // The event hook wraps its payload to carry the shell's parent, from which the
            // agent process is found by walking up the tree.
            if let ppid = obj["ai_ppid"] as? Int, let payload = obj["payload"] as? [String: Any] {
                if let sid = payload["session_id"] as? String, resolvedPPID[sid] != ppid {
                    resolvedPPID[sid] = ppid
                    if let agent = Proc.ancestor(of: ppid, named: Proc.agentNames) {
                        pidUpdates[sid] = agent
                    }
                }
                obj = payload
            }
            // The permission hook wraps its payload so it can carry the id it is polling on.
            if let reqID = obj["ap_request_id"] as? String, Approvals.validID(reqID),
               let payload = obj["payload"] as? [String: Any] {
                let tool = payload["tool_name"] as? String ?? "tool"
                var plan: String?
                if tool == "ExitPlanMode",
                   let input = payload["tool_input"] as? [String: Any],
                   let p = input["plan"] as? String, !p.isEmpty { plan = p }
                let session = payload["session_id"] as? String ?? ""
                let key = Self.callKey(tool: tool, input: payload["tool_input"])
                // PermissionRequest carries no tool_use_id; the PreToolUse just before it does.
                let preKey = Self.preKey(session: session, callKey: key)
                let toolUseID = preToolIDs.removeValue(forKey: preKey)
                let approval = Approval(
                    id: reqID,
                    session: session,
                    tool: tool,
                    detail: plan != nil ? "proposed a plan — review it here"
                        : Self.describe(tool: tool, input: payload["tool_input"]) ?? tool,
                    // A plan takes longer to read than a shell command does.
                    deadline: Date().addingTimeInterval(plan != nil ? 50 : 19),
                    plan: plan,
                    cwd: payload["cwd"] as? String,
                    fullInput: Self.fullText(tool: tool, input: payload["tool_input"]),
                    rule: AlwaysAllow.rule(tool: tool, input: payload["tool_input"] as? [String: Any],
                                           cwd: payload["cwd"] as? String),
                    callKey: key,
                    toolUseID: toolUseID)
                approvals.append(approval)
                obj = payload
            }
            guard let session = obj["session_id"] as? String else { continue }
            let event = Self.canonical(obj["hook_event_name"] as? String ?? "")
            if obj["tool_name"] as? String == "ExitPlanMode",
               let input = obj["tool_input"] as? [String: Any],
               let p = input["plan"] as? String, !p.isEmpty {
                planUpdates[session] = Plan(markdown: p)
            }
            var state = updates[session] ?? carried[session] ?? LiveState()
            state.at = stamp ?? (replay ? .distantPast : Date())

            switch event {
            case "PreToolUse", "PostToolUse":
                revived.insert(session)
                answered.insert(session)      // the turn moved on; no question is outstanding
                state.inTool = event == "PreToolUse"
                // Cursor's shell hooks name no tool and put the command at the top level, so
                // reading the fields literally blanked the row for the whole run. An event we
                // cannot read leaves the last known activity alone rather than erasing it.
                state.active = true
                if let a = Self.activity(from: obj) {
                    state.tool = a.tool
                    state.detail = a.detail
                    if event == "PreToolUse", let d = a.detail {
                        state.trail.append("\(a.tool ?? "tool"): \(d)")
                        if state.trail.count > 6 { state.trail.removeFirst() }
                    }
                }
                // Blocked on a person, whichever path answers it. Set last, because the
                // reset this replaced erased it every time; and only on the Pre event —
                // PostToolUse for the same tool means the answer already came back.
                state.waiting = event == "PreToolUse"
                    && obj["tool_name"] as? String == "AskUserQuestion"
                if event == "PreToolUse",
                   let tid = obj["tool_use_id"] as? String, !tid.isEmpty,
                   let tool = obj["tool_name"] as? String {
                    let key = Self.callKey(tool: tool, input: obj["tool_input"])
                    preToolIDs[Self.preKey(session: session, callKey: key)] = tid
                }
                // The call ran — settle only the approval paired with this tool_use_id.
                if event == "PostToolUse",
                   let tid = obj["tool_use_id"] as? String, !tid.isEmpty {
                    approvals.removeAll { $0.toolUseID == tid }
                    settled.append(tid)
                }
            case "Notification", "PermissionRequest":
                // `idle_prompt` just means the session finished its turn and is sitting at a
                // prompt — it fires constantly for every session and is not a request for you.
                // Only a genuine ask should raise a card, a badge, or a desktop alert.
                let kind = obj["notification_type"] as? String ?? ""
                let msg = obj["message"] as? String ?? "needs your input"
                // Status, not a question: "Claude Code login successful" is news, not a block.
                // Real asks arrive as PermissionRequest or AskUserQuestion, which have their
                // own paths, so treating an unknown status as an ask only ever cries wolf.
                if event == "Notification", Self.informational(kind) { break }
                if kind == "idle_prompt" {
                    // Sitting at a prompt is the clearest "not working" signal there is.
                    state.waiting = false
                    state.inTool = false
                    state.tool = nil
                    state.detail = nil
                    state.active = false
                } else {
                    state.waiting = true
                    state.detail = msg
                    attention.append((session, msg, true))
                }
            case "StopFailure":
                // StopFailure also fires on ordinary non-clean stops (an interrupt, for example)
                // with no error_type at all. Only a named failure — rate_limit, overloaded,
                // billing_error — actually means the session died.
                state.inTool = false        // however it stopped, no tool is running now
                guard let why = obj["error_type"] as? String, !why.isEmpty else {
                    state.waiting = false
                    break
                }
                fails[session] = why
                state.waiting = false
                state.active = false        // a dead session is not mid-turn
                state.detail = "died: \(why)"
                attention.append((session, "died: \(why)", true))
            case "Stop", "SessionEnd":
                // Only announce a finish that followed real work, not an idle re-stop.
                if state.tool != nil { attention.append((session, "finished", false)) }
                state.waiting = false
                state.inTool = false
                state.tool = nil
                state.detail = nil
                state.active = false
            case "UserPromptSubmit":
                revived.insert(session)
                state.active = true
                // Typed while a tool runs, the prompt is only queued and the tool is still open;
                // clearing it let a long command's row go idle. Esc ends a tool via StopFailure.
                if !state.inTool { state.detail = "thinking" }
                state.waiting = false
            case "SessionStart" where obj["source"] as? String == "resume":
                // Resuming writes to the transcript, so the mtime guess called every resumed
                // session working; it sits at a prompt until a prompt or tool call opens a turn.
                state.active = false
            default: break
            }
            updates[session] = state
        }
        // Replay must not re-raise cards or settle ones that are already gone.
        if replay { attention = []; approvals = []; questions = []; settled = [] }
        guard !updates.isEmpty || !attention.isEmpty || !approvals.isEmpty
                || !questions.isEmpty || !fails.isEmpty || !revived.isEmpty
                || !planUpdates.isEmpty || !pidUpdates.isEmpty || !answered.isEmpty
                || !settled.isEmpty else { return }
        // Carry state forward on the drain queue. Reading the published `live` from here raced
        // the main thread's merge of the same dictionary, which is a crash, not a stale read.
        carried.merge(updates) { _, new in new }
        let cutoff = Date().addingTimeInterval(-3600)
        carried = carried.filter { $0.value.at > cutoff }
        // shortcut: arbitrary eviction; fine while a PermissionRequest lands right after its PreToolUse.
        if preToolIDs.count > 256 {
            let drop = preToolIDs.count - 128
            for k in preToolIDs.keys.prefix(drop) { preToolIDs.removeValue(forKey: k) }
        }
        DispatchQueue.main.async {
            self.live.merge(updates) { _, new in new }
            self.plans.merge(planUpdates) { _, new in new }
            self.pids.merge(pidUpdates) { _, new in new }
            for s in revived { self.failures.removeValue(forKey: s) }
            for s in answered { self.pendingQuestions.removeValue(forKey: s) }
            if !fails.isEmpty { self.failures.merge(fails) { _, new in new } }
            for q in questions {
                self.pendingQuestions[q.session] = q
                self.onQuestion?(q)
            }
            // Settles first: a batch that both withdraws and re-asks must drop before raising.
            for s in settled { self.onSettled?(s) }
            for a in approvals { self.onApproval?(a) }
            for (s, m, needs) in attention { self.onAttention?(s, m, needs) }
        }
    }

    /// Forget entries that went quiet an hour ago, mirroring the drain's own carry cutoff.
    /// Open tools are kept: their staleness is judged by process liveness, not by the clock.
    func prune(before cutoff: Date) {
        // Open tools are exempt from the hour — a build can outlast it — but not forever:
        // six hours is longer than any real tool call and stops killed sessions accreting.
        let hard = cutoff.addingTimeInterval(-5 * 3600)
        let kept = live.filter { $0.value.at > ($0.value.inTool ? hard : cutoff) }
        if kept.count != live.count { live = kept }
        // Questions whose hook has gone are deliberately kept: the card stays on screen as a
        // read-only copy of what Claude is now asking in the chat, and clears when the turn
        // moves on. Pruning them here made the copy vanish the instant it appeared.
    }

    /// Notifications that report an outcome rather than ask for one.
    static func informational(_ kind: String) -> Bool {
        kind.hasSuffix("_success") || kind.hasSuffix("_failure") || kind.hasPrefix("auth")
    }

    /// Map every vendor's spelling onto one vocabulary.
    ///
    /// Claude Code sends PascalCase (`PreToolUse`), Cursor sends camelCase with its own names
    /// (`preToolUse`, `beforeSubmitPrompt`, `afterShellExecution`). The switch below only ever
    /// saw Claude's, so Cursor events landed in the spool and were silently discarded — the
    /// rows looked static while the data was arriving all along.
    /// What a tool event says the agent is doing, across vendors that describe it differently.
    ///
    /// Cursor's shell hooks name no tool and put the command at the top level. Returning nil for
    /// an event we cannot read leaves the last known activity in place, which reads better than
    /// blanking the row mid-run.
    static func activity(from obj: [String: Any]) -> (tool: String?, detail: String?)? {
        // An agent asking a question is blocked on a person, so the question itself is the
        // status. When the island is not up to raise a card the hook defers to the terminal,
        // and without this the bar could only manage a generic "needs your permission".
        if obj["tool_name"] as? String == "AskUserQuestion",
           let input = obj["tool_input"] as? [String: Any],
           let qs = input["questions"] as? [[String: Any]],
           let q = qs.first?["question"] as? String, !q.isEmpty {
            return ("AskUserQuestion", q.count > 60 ? String(q.prefix(60)) + "…" : q)
        }
        if let name = obj["tool_name"] as? String {
            return (name, describe(tool: name, input: obj["tool_input"]))
        }
        if let command = obj["command"] as? String, !command.isEmpty {
            return ("Shell", describe(tool: "Shell", input: ["command": command]))
        }
        return nil
    }

    /// Same call, same key: an ask and the PreToolUse that carried its tool_use_id.
    static func callKey(tool: String, input: Any?) -> String { tool + "\u{1F}" + (fullText(tool: tool, input: input) ?? "") }

    /// Drain-queue key for the PreToolUse → PermissionRequest pairing.
    static func preKey(session: String, callKey: String) -> String {
        session + "\u{1E}" + callKey
    }

    /// The whole ask, not the one-line summary the row shows.
    static func fullText(tool: String, input: Any?) -> String? {
        guard let d = input as? [String: Any] else { return nil }
        if let c = (d["command"] as? String) ?? (d["cmd"] as? String) { return c }
        if let p = d["file_path"] as? String {
            var out = p
            if let new = (d["new_string"] as? String) ?? (d["content"] as? String) {
                out += "\n\n" + new
            }
            return out
        }
        guard let data = try? JSONSerialization.data(withJSONObject: d,
                                                     options: [.prettyPrinted, .sortedKeys])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func canonical(_ raw: String) -> String {
        switch raw {
        // Claude Code — already canonical
        case "PreToolUse", "PostToolUse", "Notification", "PermissionRequest",
             "Stop", "SessionEnd", "SessionStart", "UserPromptSubmit", "StopFailure":
            return raw
        // Cursor
        case "preToolUse", "beforeShellExecution", "beforeMCPExecution", "beforeReadFile":
            return "PreToolUse"
        case "postToolUse", "afterShellExecution", "afterMCPExecution", "afterFileEdit":
            return "PostToolUse"
        case "afterAgentResponse", "stop":            return "Stop"
        case "sessionStart", "subagentStart":         return "SessionStart"
        case "sessionEnd", "subagentStop":            return "SessionEnd"
        case "beforeSubmitPrompt":                    return "UserPromptSubmit"
        case "afterAgentThought":                     return "PostToolUse"
        // Gemini CLI (hooks/types.d.ts HookEventName)
        case "BeforeTool":                            return "PreToolUse"
        case "AfterTool":                             return "PostToolUse"
        case "BeforeAgent":                           return "UserPromptSubmit"
        case "AfterAgent":                            return "Stop"
        default:
            // Unknown spellings normalise to PascalCase rather than being dropped, so a vendor
            // adding an event degrades to "something happened" instead of silence.
            guard let f = raw.first else { return raw }
            return f.uppercased() + raw.dropFirst()
        }
    }

    /// One short human line for what the tool is doing — the thing worth reading at a glance.
    private static func describe(tool: String?, input: Any?) -> String? {
        guard let tool else { return nil }
        let d = input as? [String: Any] ?? [:]
        // The model writes an active-voice summary for most calls ("Debug why hook writes
        // nothing live"); the raw command is what three identical `python3 - <<'PY'` lines
        // look like in a notch. Prefer the sentence, keep the command for the expanded card.
        if let described = (d["description"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !described.isEmpty {
            return described.count > 52 ? String(described.prefix(52)) + "…" : described
        }
        func short(_ s: String?, _ n: Int = 44) -> String? {
            guard let s, !s.isEmpty else { return nil }
            let one = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
            return one.count > n ? String(one.prefix(n)) + "…" : one
        }
        switch tool {
        case "Bash", "Shell", "run_terminal_cmd", "run_shell_command":
            return short((d["command"] as? String) ?? (d["cmd"] as? String))
        case "Read", "Edit", "Write", "read_file", "write_file", "replace":
            let p = (d["file_path"] as? String) ?? ""
            return "\(tool) \((p as NSString).lastPathComponent)"
        case "Grep":  return "Grep \(short(d["pattern"] as? String, 28) ?? "")"
        case "Task":  return short(d["description"] as? String)
        default:      return tool
        }
    }
}
