import Foundation

/// Answers the blocked hook by dropping a file where it is polling, and proves the app is
/// alive so the hook knows anyone is home to ask.
enum Approvals {
    /// Request ids come off the spool and become filenames. They are generated as
    /// "aq-<pid>-<ts>", so anything else is either a bug or someone aiming a write at a path
    /// of their choosing — reject rather than sanitise, since there is no valid odd id.
    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// The hooks have always honoured AGENTISLAND_DECISIONS; the app did not, so the two sides
    /// disagreed the moment anyone set it — and the island's own write could never be pointed at
    /// a scratch directory, which is why the suite could only ever fake this file in Python.
    static let decisionsDir = ProcessInfo.processInfo.environment["AGENTISLAND_DECISIONS"]
        ?? "/tmp/agentisland-decisions"
    static let aliveFile = "/tmp/agentisland.alive"

    /// The directory lives in world-writable /tmp, and a file in it approves a shell command, so
    /// it is owner-only: otherwise any local process could answer on the user's behalf.
    @discardableResult
    private static func ensureDir() -> Bool {
        try? FileManager.default.createDirectory(
            atPath: decisionsDir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: decisionsDir)
        // A file in here approves a shell command, and /tmp is world-writable. chmod only
        // succeeds on a directory we own, so ownership is the thing worth checking: one
        // somebody else pre-created is one they can plant an approval in.
        return TmpDir.ours(decisionsDir)
    }

    /// Drop the engagement mark so a hook we can no longer honour stops waiting on us and
    /// falls through to the terminal immediately, instead of burning its whole ceiling.
    static func release(_ id: String) {
        guard validID(id) else { return }
        let p = (decisionsDir as NSString).appendingPathComponent(id + ".touched")
        try? FileManager.default.removeItem(atPath: p)
    }

    /// Mark that the reader is engaged with this card, so the hook waits its full window
    /// rather than falling through to the terminal.
    static func touch(_ id: String) {
        guard validID(id) else { return }
        ensureDir()
        let p = (decisionsDir as NSString).appendingPathComponent(id + ".touched")
        // Re-stamped on every interaction so the hook's grace slides forward — driven by real
        // input, not a timer, which stalled whenever AppKit was tracking the mouse.
        if FileManager.default.fileExists(atPath: p) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: p)
        } else {
            FileManager.default.createFile(atPath: p, contents: nil,
                                           attributes: [.posixPermissions: 0o600])
        }
    }

    /// Tell the hook to stand down so Claude's own picker can appear. Without this the turn
    /// stays held for the rest of the ceiling and "open in terminal" lands on nothing.
    static func skip(_ id: String) {
        guard validID(id) else { return }
        ensureDir()
        FileManager.default.createFile(
            atPath: (decisionsDir as NSString).appendingPathComponent(id + ".skip"),
            contents: nil, attributes: [.posixPermissions: 0o600])
    }

    /// Answer a question by writing the chosen label where the hook is polling.
    /// One write for the whole ask; the hook validates every entry against what it offered.
    static func answer(_ question: Question, picks: [String: [String]],
                       typed: [String: String] = [:]) -> Bool {
        guard validID(question.id) else { return false }
        ensureDir()
        var body: [String: Any] = [:]
        for item in question.items {
            let chosen = picks[item.text] ?? []
            // Typed text travels marked rather than as a bare string, so the hook can keep
            // refusing anything that is neither an offered label nor a deliberate answer.
            let free = (typed[item.text] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !free.isEmpty {
                body[item.text] = item.multi ? chosen.map { $0 as Any } + [["other": free]]
                                             : ["other": free]
                continue
            }
            guard !chosen.isEmpty else { continue }
            body[item.text] = item.multi ? chosen : chosen[0]
        }
        guard body.count == question.items.count,
              let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        let path = (decisionsDir as NSString).appendingPathComponent(question.id)
        // This file holds the question and what the user typed in answer to it — the most
        // private thing in a world-writable directory. `Data.write(.atomic)` takes the process
        // umask, which made it 0644 while every other mark beside it was 0600. Create it owner-
        // only and rename into place: rename(2) is atomic, so the hook never reads half of it.
        let part = path + ".part"
        guard FileManager.default.createFile(atPath: part, contents: data,
                                             attributes: [.posixPermissions: 0o600]) else {
            return false
        }
        guard rename(part, path) == 0 else {
            try? FileManager.default.removeItem(atPath: part)
            return false
        }
        return true
    }

    /// The hook deletes the file the moment it reads it, so a file still sitting there means
    /// nobody was listening. Silently writing into the void is how a set of answers the user
    /// actually gave went nowhere.
    static func wasRead(_ id: String, within: TimeInterval = 3, then: @escaping (Bool) -> Void) {
        let path = (decisionsDir as NSString).appendingPathComponent(id)
        let deadline = Date().addingTimeInterval(within)
        func poll() {
            if !FileManager.default.fileExists(atPath: path) { then(true); return }
            guard Date() < deadline else {
                try? FileManager.default.removeItem(atPath: path)   // nobody will ever read it
                then(false); return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: poll)
        }
        poll()
    }

    /// This file is the one that says a shell command may run, so it gets exactly the care the
    /// answer file gets: refuse a directory that is not ours, create the file owner-only, and
    /// rename it into place so the hook never reads half of it.
    /// A denial reason rides on the lines after the verdict, so the hook reads the word that
    /// decides whether a command runs from line 1 alone and free text can never become it.
    static func decide(_ approval: Approval, allow: Bool, reason: String = "") {
        guard validID(approval.id), ensureDir() else { return }
        let path = (decisionsDir as NSString).appendingPathComponent(approval.id)
        let part = path + ".part"
        var body = allow ? "allow" : "deny"
        let note = cleanReason(reason)
        if !allow, !note.isEmpty { body += "\n" + note }
        guard FileManager.default.createFile(
                atPath: part, contents: Data(body.utf8),
                attributes: [.posixPermissions: 0o600]) else { return }
        if rename(part, path) != 0 { try? FileManager.default.removeItem(atPath: part) }
    }

    /// The reason reaches the agent as JSON, so strip what would make it unreadable there and
    /// cap it: the hook enforces the same 2000 again, since either side can be the older one.
    static let reasonLimit = 2000
    static func cleanReason(_ raw: String) -> String {
        let kept = raw.unicodeScalars.filter { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(kept))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(reasonLimit).description
    }

    /// The hook treats a heartbeat older than 15s as "no island", so beat well inside that.
    static func startHeartbeat() -> Timer {
        touch()
        return Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in touch() }
    }

    private static func touch() {
        let fm = FileManager.default
        if fm.fileExists(atPath: aliveFile) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: aliveFile)
        } else {
            // Owner-only like every other file this app puts in /tmp. It carries no content,
            // but a world-writable heartbeat is one another account could forge.
            fm.createFile(atPath: aliveFile, contents: Data(),
                          attributes: [.posixPermissions: 0o600])
        }
    }
}
