import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = AgentStore()
    private let status = StatusStore()
    private var island: Island!
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ note: Notification) {
        store.start()
        status.start()
        Notifier.requestAuthorization()
        island = Island(store: store, status: status)
        island.install()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "circle.hexagongrid",
                                     accessibilityDescription: "AgentIsland")
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        _ = Updater.shared   // arms Sparkle's daily timer now, not when Settings first opens
    }

    /// Right-click is where macOS users look for a status item's menu; left-click stays the island.
    @objc private func toggle() {
        guard NSApp.currentEvent?.type == .rightMouseUp, let button = statusItem?.button else {
            island.toggle(); return
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let check = menu.addItem(withTitle: "Check for Updates\u{2026}",
                                 action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        check.isEnabled = Updater.shared.available
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit AgentIsland",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func checkForUpdates() { Updater.shared.check() }
}

@main
@MainActor
struct AgentIslandApp {
    static func main() {
        // Pure text logic is worth checking without a window; the suite drives this.
        if CommandLine.arguments.contains("--check-prompts") { exit(PromptCheck.run()) }
        if CommandLine.arguments.contains("--costs-json") { print(Costs.json()); exit(0) }
        if CommandLine.arguments.contains("--check-proc") { exit(ProcCheck.run()) }
        if CommandLine.arguments.contains("--check-diff") { exit(DiffCheck.run()) }
        if CommandLine.arguments.contains("--check-host") { exit(HostCheck.run()) }
        // The island's own half of the round trip, headlessly. Everything the suite proved
        // before this wrote the decision file from Python — so "clicking allow produces
        // something the hook accepts" was the one step never actually tested.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--decide"), args.count > i + 2 {
            // A fourth argument is the denial reason, so the suite exercises the real writer
            // rather than a file it composed itself.
            let why = args.count > i + 3 ? args[i + 3] : ""
            Approvals.decide(Approval(id: args[i + 1], session: "s", tool: "Bash",
                                      detail: "", deadline: Date().addingTimeInterval(60)),
                             allow: args[i + 2] == "allow", reason: why)
            exit(0)
        }
        // Same path the Settings button takes, so what ships in an issue can be checked here.
        if CommandLine.arguments.contains("--diagnostics") {
            guard let dir = Diagnostics.export() else { print("export failed"); exit(1) }
            print(dir.path); exit(0)
        }
        // Dump one session's recent tool calls, so the parser can be asserted on real data.
        if let i = CommandLine.arguments.firstIndex(of: "--console"),
           let session = CommandLine.arguments.dropFirst(i + 1).first {
            let cwd = CommandLine.arguments.dropFirst(i + 2).first
            let t0 = Date()
            let feed = Console.recent(session: session, cwd: cwd)
            let ms = Date().timeIntervalSince(t0) * 1000
            let said = feed.filter(\.isSaid).count
            print(String(format: "%d entries (%d said, %d ran) in %.1f ms",
                         feed.count, said, feed.count - said, ms))
            var ordered = true
            var last: Date?
            for e in feed {
                if let a = last, let b = e.at, b < a { ordered = false }
                last = e.at ?? last
                switch e.kind {
                case .said(let t):
                    print("SAID " + t.replacingOccurrences(of: "\n", with: " ").prefix(88))
                case .ran(let tool, let why, let cmd, let secs, let failed):
                    print("RAN  \(tool) · \(cmd ?? "-") · \(why.prefix(50)) · "
                          + (secs.map { String(format: "%.1fs", $0) } ?? "-")
                          + (failed ? " FAILED" : ""))
                }
            }
            print("chronological: \(ordered ? "yes" : "NO")")
            let chunks = Console.group(feed)
            let runs = chunks.filter { if case .ran = $0.kind { return true }; return false }
            let sizes = runs.map { c -> Int in
                if case .ran(let items) = c.kind { return items.count }; return 0
            }
            print("grouped into \(chunks.count) chunks "
                  + "(\(chunks.count - runs.count) said, \(runs.count) tool-runs "
                  + "of \(sizes.reduce(0,+)) calls; largest run \(sizes.max() ?? 0))")
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--tool-calls"),
           let session = CommandLine.arguments.dropFirst(i + 1).first {
            let cwd = CommandLine.arguments.dropFirst(i + 2).first
            for c in ToolCalls.recent(session: session, cwd: cwd, limit: 8) {
                let state = c.isError ? "ERR" : c.running ? "RUN" : "ok "
                print("\(state) \(c.tool.padding(toLength: min(14, max(c.tool.count, 14)), withPad: " ", startingAt: 0)) "
                      + "| \(c.duration ?? "-") | cmd=\(c.command ?? "-") | why=\(c.why.prefix(56))"
                      + (c.isAgent ? " | agent=\(c.subagentKind ?? "")" : "")
                      + "\n      out=\(c.response?.prefix(60) ?? "<none>")")
            }
            exit(0)
        }
        // Run the explain button's whole path for real — prompt, headless call, sweep — so it
        // can be measured and asserted on without anyone clicking a card.
        if let i = CommandLine.arguments.firstIndex(of: "--explain"),
           let session = CommandLine.arguments.dropFirst(i + 1).first {
            let cwd = CommandLine.arguments.dropFirst(i + 2).first
            let item = QuestionItem(
                header: "Approach", text: "How should the card handle options that overflow?",
                multi: false,
                options: [QuestionOption(label: "Scroll the options, pin the controls",
                                         detail: "header and footer stay fixed", preview: ""),
                          QuestionOption(label: "Grow the card and scroll the panel",
                                         detail: "one scroll region for everything", preview: "")])
            let start = Date()
            Explain.run(item: item, session: session, cwd: cwd) { text in
                print(String(format: "took %.1fs", Date().timeIntervalSince(start)))
                print(text)
                exit(text.hasPrefix("Could not reach") ? 1 : 0)
            }
            RunLoop.main.run()
        }
        // Synchronous probe of one remote, for the suite: async polling can't be asserted on.
        if let i = CommandLine.arguments.firstIndex(of: "--probe-remote"),
           let host = CommandLine.arguments.dropFirst(i + 1).first {
            let agents = RemoteSource.probe(host: host)
            for a in agents {
                print("\(a.vendor.rawValue) \(a.sessionId) state=\(a.state ?? "-") "
                      + "title=\(a.titleOverride ?? "-")")
            }
            exit(agents.isEmpty ? 1 : 0)
        }
        // One vendor's rows as the panel would get them, so a fixture HOME can be asserted on.
        if let i = CommandLine.arguments.firstIndex(of: "--discover"),
           let v = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Vendor.init) {
            let all: [AgentSource] = [ClaudeSource(), CodexSource(), CursorSource(),
                                      GeminiSource(), OpenCodeSource()]
            for a in all.filter({ $0.vendor == v && $0.isAvailable }).flatMap({ $0.discover() }) {
                print("\(a.sessionId) | state=\(a.state ?? "-") | name=\(a.name ?? "-") "
                      + "| title=\(a.titleOverride ?? "-") | prompt=\(a.promptOverride ?? "-") "
                      + "| cwd=\(a.cwd ?? "-") | ctx=\(a.contextPctOverride.map(String.init) ?? "-") "
                      + "| pid=\(a.pid.map(String.init) ?? "-")")
            }
            exit(0)
        }
        // Discovery only, against whatever HOME points at, so a synthetic fleet can be measured
        // without a window and without touching the real panel.
        if let i = CommandLine.arguments.firstIndex(of: "--benchmark-discovery") {
            let runs = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Int.init) ?? 3
            let sources: [AgentSource] = [ClaudeSource(), CodexSource(), CursorSource(),
                                          GeminiSource(), OpenCodeSource(), RemoteSource()]
            for run in 1...runs {
                var line = "run \(run):"
                var total = 0.0
                var cwds: [String] = []
                for src in sources where src.isAvailable {
                    let t = Date()
                    let found = src.discover()
                    let dt = Date().timeIntervalSince(t)
                    total += dt
                    cwds += found.filter { $0.remoteHost == nil }.compactMap(\.cwd)
                    line += String(format: " %@ %d/%.3fs", src.vendor.rawValue, found.count, dt)
                }
                // The rebuild's per-row branch read, so its cost shows beside discovery's.
                let t = Date()
                let branches = cwds.compactMap(Git.info(cwd:)).count
                let dt = Date().timeIntervalSince(t)
                total += dt
                line += String(format: " git %d/%.4fs", branches, dt)
                print(line + String(format: "  total %.3fs  %@", total, Shell.spawnsSinceLastCheck()))
            }
            exit(0)
        }

        // The routing harness drives the real row-click path for one process, so the hit rate it
        // measures is the app's own resolution and not a reimplementation of it.
        if let i = CommandLine.arguments.firstIndex(of: "--jump-pid"),
           let pid = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Int.init) {
            ProcEnv.prime(pids: [pid])   // resolve() reads a cache the refresh normally fills
            let host = HostTerminal.resolve(pid: pid)
            print("host=\(host.name) precise=\(host.isPrecise) target=\(host.target ?? "-")")
            exit(host.jump() ? 0 : 1)
        }
        // The notch's reply path, minus the text field: proves a line reaches that session's own terminal.
        if let i = CommandLine.arguments.firstIndex(of: "--send-pid"), CommandLine.arguments.count > i + 2,
           let pid = Int(CommandLine.arguments[i + 1]) {
            ProcEnv.prime(pids: [pid])
            let host = HostTerminal.resolve(pid: pid)
            print("host=\(host.name) canWrite=\(TerminalWrite.canWrite(host))")
            exit(TerminalWrite.send(CommandLine.arguments[i + 2], to: host) ? 0 : 1)
        }
        // One island only. launchd starts it at login and install.sh starts it again, so without
        // this the notch quietly carries two bars drawing over each other. A LaunchServices check
        // misses: started straight from a shell or by launchd the process is not registered as an
        // app yet, so it sees nobody. An advisory lock answers the same question whatever started
        // it, and the kernel drops it when the process dies, however it dies.
        let lock = Darwin.open("/tmp/agentisland.lock", O_CREAT | O_RDWR, 0o600)
        if lock >= 0, flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu-bar app: no Dock icon
        app.run()
        _ = delegate                          // keep the delegate alive for the app's lifetime
    }
}
