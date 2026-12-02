import Foundation

/// The structured edit behind an Edit/Write/MultiEdit ask. `Approval.fullInput` cannot carry
/// this: `HookStream.fullText` drops `old_string`, and it is also the dedupe identity (`callKey`)
/// matched against PostToolUse, so widening it would silently break that match.
struct EditInput: Equatable, Hashable {
    let path: String
    /// One replacement. MultiEdit sends several; Edit one; Write one with an empty `before`.
    struct Change: Equatable, Hashable {
        let before: String
        let after: String
    }
    let changes: [Change]

    /// nil for anything that is not a file edit — the card then renders exactly as before.
    static func from(tool: String, input: Any?) -> EditInput? {
        guard let d = input as? [String: Any],
              let path = d["file_path"] as? String, !path.isEmpty else { return nil }
        if let edits = d["edits"] as? [[String: Any]], !edits.isEmpty {
            let changes = edits.compactMap { e -> Change? in
                guard let new = e["new_string"] as? String else { return nil }
                return Change(before: e["old_string"] as? String ?? "", after: new)
            }
            return changes.isEmpty ? nil : EditInput(path: path, changes: changes)
        }
        // Write sends `content` and no old_string: the whole file is the addition.
        if let new = (d["new_string"] as? String) ?? (d["content"] as? String) {
            return EditInput(path: path, changes: [Change(before: d["old_string"] as? String ?? "",
                                                          after: new)])
        }
        _ = tool
        return nil
    }

    var fileName: String { (path as NSString).lastPathComponent }
}

/// One rendered diff line. `kind` is what the view colours by; there is no syntax highlighting
/// anywhere in this app and a diff is not the place to introduce one.
struct DiffLine: Equatable, Identifiable {
    enum Kind: Equatable { case added, removed, context }
    let kind: Kind
    let text: String
    let id: Int
}

enum EditDiff {
    /// One LCS per distinct ask, not per call. While a card is up the poll runs at 16 Hz and
    /// the window, the shell and the card each ask for counts and preview, so the uncached
    /// version ran the full table several times a frame. Bounded to the handful of asks that
    /// can be on screen at once; `EditInput` is a value type, so it is a sound key.
    /// The UI reads this on the main actor and `DiffCheck` reads it off one, so the lock is
    /// what keeps that honest rather than relying on the two never sharing a process.
    private static var memo: [EditInput: [DiffLine]] = [:]
    private static let memoLock = NSLock()

    /// Every change in the ask, concatenated, with a blank context separator between hunks.
    static func lines(_ input: EditInput) -> [DiffLine] {
        memoLock.lock()
        let hit = memo[input]
        memoLock.unlock()
        if let hit { return hit }
        // Built outside the lock: the LCS is the slow part, and a duplicate build costs less
        // than holding the lock across it would.
        let computed = build(input)
        memoLock.lock()
        if memo.count > 24 { memo.removeAll() }
        memo[input] = computed
        memoLock.unlock()
        return computed
    }

    private static func build(_ input: EditInput) -> [DiffLine] {
        var out: [DiffLine] = []
        for change in input.changes {
            if !out.isEmpty { out.append(DiffLine(kind: .context, text: "", id: out.count)) }
            for l in diff(old: split(change.before), new: split(change.after)) {
                out.append(DiffLine(kind: l.kind, text: l.text, id: out.count))
            }
        }
        return out
    }

    static func counts(_ input: EditInput) -> (added: Int, removed: Int) {
        var a = 0, r = 0
        for l in lines(input) {
            if l.kind == .added { a += 1 } else if l.kind == .removed { r += 1 }
        }
        return (a, r)
    }

    /// `main.swift  -3 +7` — the one line that must fit the default card.
    static func summary(_ input: EditInput) -> String {
        let c = counts(input)
        return "\(input.fileName)  -\(c.removed) +\(c.added)"
    }

    /// The first few lines that actually changed, for the compact card. Context is skipped:
    /// at two or three lines of room, an unchanged line is the one thing worth nothing.
    static func preview(_ input: EditInput, limit: Int) -> [DiffLine] {
        Array(lines(input).filter { $0.kind != .context }.prefix(limit))
    }

    private static func split(_ s: String) -> [String] {
        s.isEmpty ? [] : s.components(separatedBy: "\n")
    }

    /// Line-based LCS. Bounded because a Write can be a whole file and the card is 300pt tall:
    /// past the cap the halves are reported wholesale rather than aligned, which costs accuracy
    /// in a place nobody can scroll to anyway.
    private static func diff(old: [String], new: [String]) -> [(kind: DiffLine.Kind, text: String)] {
        // Trim the common head and tail first: a one-line edit inside a long block is the
        // common case, and this alone usually leaves an LCS of a handful of lines.
        var head = 0
        while head < old.count, head < new.count, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < old.count - head, tail < new.count - head,
              old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let o = Array(old[head..<(old.count - tail)])
        let n = Array(new[head..<(new.count - tail)])

        var out: [(kind: DiffLine.Kind, text: String)] = []
        if head > 0 { out.append((.context, old[head - 1])) }
        if o.count * n.count > 250_000 || o.count > 2_000 || n.count > 2_000 {
            out += o.map { (.removed, $0) } + n.map { (.added, $0) }
        } else {
            var table = [[Int]](repeating: [Int](repeating: 0, count: n.count + 1),
                                count: o.count + 1)
            for i in stride(from: o.count - 1, through: 0, by: -1) {
                for j in stride(from: n.count - 1, through: 0, by: -1) {
                    table[i][j] = o[i] == n[j] ? table[i + 1][j + 1] + 1
                        : max(table[i + 1][j], table[i][j + 1])
                }
            }
            var i = 0, j = 0
            while i < o.count, j < n.count {
                if o[i] == n[j] { out.append((.context, o[i])); i += 1; j += 1 }
                else if table[i + 1][j] >= table[i][j + 1] { out.append((.removed, o[i])); i += 1 }
                else { out.append((.added, n[j])); j += 1 }
            }
            while i < o.count { out.append((.removed, o[i])); i += 1 }
            while j < n.count { out.append((.added, n[j])); j += 1 }
        }
        if tail > 0 { out.append((.context, old[old.count - tail])) }
        return out
    }
}

/// Pure-logic checks the suite can run without a window, the shape `PromptCheck` already uses.
enum DiffCheck {
    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ got: String = "") {
            print((ok ? "  ok   " : "  FAIL ") + name + (ok || got.isEmpty ? "" : " — \(got)"))
            if !ok { failures += 1 }
        }

        let edit = EditInput.from(tool: "Edit", input: [
            "file_path": "/repo/Sources/main.swift",
            "old_string": "let a = 1\nlet b = 2\nlet c = 3",
            "new_string": "let a = 1\nlet b = 20\nlet c = 3\nlet d = 4",
        ])
        check("Edit yields a structured input", edit != nil)
        if let edit {
            let c = EditDiff.counts(edit)
            check("one changed line plus one added reads -1 +2", c == (added: 2, removed: 1),
                  "\(c)")
            check("summary leads with the file name",
                  EditDiff.summary(edit) == "main.swift  -1 +2", EditDiff.summary(edit))
            check("preview skips context and respects its limit",
                  EditDiff.preview(edit, limit: 2).map(\.text) == ["let b = 2", "let b = 20"],
                  EditDiff.preview(edit, limit: 2).map(\.text).description)
        }

        // Write has no old_string; everything is an addition, and nothing is removed.
        let write = EditInput.from(tool: "Write", input: ["file_path": "/repo/new.txt",
                                                         "content": "one\ntwo"])
        check("Write counts as all additions",
              write.map { EditDiff.counts($0) == (added: 2, removed: 0) } == true,
              write.map { "\(EditDiff.counts($0))" } ?? "nil")

        let multi = EditInput.from(tool: "MultiEdit", input: [
            "file_path": "/repo/a.swift",
            "edits": [["old_string": "x", "new_string": "y"],
                      ["old_string": "p", "new_string": "q"]],
        ])
        check("MultiEdit carries every edit", multi?.changes.count == 2,
              "\(multi?.changes.count ?? -1)")
        check("MultiEdit totals across its edits",
              multi.map { EditDiff.counts($0) == (added: 2, removed: 2) } == true,
              multi.map { "\(EditDiff.counts($0))" } ?? "nil")

        check("a Bash ask has no edit payload",
              EditInput.from(tool: "Bash", input: ["command": "ls"]) == nil)
        check("a Read ask has no edit payload (no new text)",
              EditInput.from(tool: "Read", input: ["file_path": "/repo/a.swift"]) == nil)

        // A whole-file rewrite must terminate and stay bounded, not hang the card.
        let big = (0..<4_000).map { "line \($0)" }.joined(separator: "\n")
        let huge = EditInput.from(tool: "Write", input: ["file_path": "/r/big.txt",
                                                         "content": big])
        check("a 4000-line write still produces a diff",
              huge.map { EditDiff.lines($0).count >= 4_000 } ?? false)

        print(failures == 0 ? "diff: all green" : "diff: \(failures) failure(s)")
        return failures == 0 ? 0 : 1
    }
}
