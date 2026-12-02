import SwiftUI

/// Resting state: hugs the notch. Stays visible whenever anything is live, because a status
/// surface you must hover to discover is not a status surface.
struct CollapsedView: View {
    @ObservedObject var store: AgentStore
    let notchWidth: CGFloat
    /// True while the pointer is on the notch. At rest the bar stays narrow so the menu bar
    /// beside the notch keeps working; pointing at it widens the bar to show what is running.
    var revealed: Bool = false
    /// Nothing running, nothing waiting, pointer elsewhere: say the least the bar can say.
    var quiet: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Content is never allowed nearer the notch than this — text sliding under the camera
    /// housing is the one thing that makes the bar look broken.
    static let notchMargin: CGFloat = 14
    /// At rest only pulse + avatar (left) and bare counts (right): the 220pt sentence covered the
    /// menus and icons beside the notch while any agent ran. Hovering the notch brings the words.
    static let restSide: CGFloat = 52   // 4 + 15 pulse + 2×6 + 19 avatar; fits counts up to 99/99

    /// Each side is sized to what it holds and never mirrored; `Island.shellOffsetX` keeps the gap on the notch.
    static func sides(revealed: Bool, left leftText: String? = nil,
                      right rightText: String? = nil) -> (left: CGFloat, right: CGFloat) {
        guard revealed else { return (restSide, rightText == nil ? 0 : restSide) }
        // pulse + avatar + gaps on the left; the counts render a point larger on the right.
        let l = max(112, min(300, 46 + CGFloat(min((leftText ?? "").count, 30)) * 6.0))
        let r = max(86, min(310, 34 + CGFloat((rightText ?? "").count) * 6.9))
        return (l, r)
    }

    /// What the bar is actually going to print, which is what its width should follow.
    var leadText: String? { lead.map { $0.activity ?? $0.displayName } }

    /// The left side: what is happening, or — when nothing is — what today has cost. The limits
    /// that used to sit opposite are in the panel's footer now; the bar keeps only what changes
    /// second to second, which is what a glance at a notch is for.
    var leftText: String? { leadText ?? spentText }

    /// Today's spend, worded so it cannot be mistaken for a remaining budget.
    var spentText: String? { usageToday.map { "spent \($0)" } }

    /// The counts, each with the noun it counts. A bare "1" beside a percentage read as one more
    /// unlabelled number; nothing said whether it was agents, minutes or a rank.
    var countsText: String? {
        guard !quiet else { return nil }
        var parts: [String] = []
        // One working agent is already said by the pulse and the row beside it; printing "1
        // working" next to two percentages only added a number to read and width to pay for.
        if store.workingCount > 1 { parts.append("\(store.workingCount) working") }
        if store.waitingCount > 0 { parts.append("\(store.waitingCount) waiting") }
        else if store.blockedCount > 0 { parts.append("\(store.blockedCount) blocked") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Everything the right side prints, so its width follows the whole line and not one part.
    /// The limits are NOT here: they cost more width on the bar than they were worth and now
    /// live along the panel's footer, where there is room for their reset times too.
    var rightText: String? { countsText }

    /// Spend and tokens for the agent the panel is reporting on, today.
    private var usageToday: String? {
        let today = Costs.today(store.costTable)
        guard !today.isEmpty else { return nil }
        let v = store.effectiveVendor
        let spend = Costs.spend(today, for: v)
        let toks = Costs.tokens(today, for: v)
        guard toks > 0 else { return nil }
        return "\(Costs.dollars(spend)) · \(Costs.tokens(toks))"
    }

    private var lead: AgentRow? {
        store.rows.first { $0.waiting } ?? store.rows.first { $0.isWorking }
    }

    var body: some View {
        HStack(spacing: 0) {
            // LEFT — who and what, hard-capped so it cannot reach the notch.
            HStack(spacing: 6) {
                // Leading edge, ahead of the Spacer: this group is trailing-aligned and clipped,
                // so anything placed after a greedy Text is the first thing cut off.
                if !quiet, let row = lead, row.workKind != .idle {
                    // Kept off the rounded corner, which was clipping it.
                    RunningPulse(kind: row.workKind).padding(.leading, 4)
                }
                Spacer(minLength: 0)
                if let row = lead {
                    AgentAvatar(seed: row.agent.sessionId, size: 19, mood: row.mood)
                    if revealed {
                        Text(row.activity ?? row.displayName)
                            .font(Theme.mono(Type.small))
                            .foregroundColor(row.waiting ? Theme.waiting : Theme.muted)
                            .lineLimit(1).truncationMode(.tail)
                            // Bounded so the text cannot grow into the pulse's place.
                            .frame(maxWidth: Self.sides(revealed: revealed, left: leftText,
                                                        right: rightText).left - 46,
                                   alignment: .trailing)
                    }
                } else if revealed, let s = spentText {
                    // Nothing running: the left carries what today cost, so the bar stays balanced
                    // and the two sides read as one sentence — spent here, left there.
                    Text(s).font(Theme.mono(Type.micro)).foregroundColor(Theme.faint).lineLimit(1)
                } else if revealed {
                    Text("idle").font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                }
            }
            .frame(width: Self.sides(revealed: revealed, left: leftText, right: rightText).left,
                   alignment: .trailing)
            .padding(.trailing, Self.notchMargin)
            .clipped()

            Spacer().frame(width: notchWidth)

            // RIGHT — counts and quota pressure, at a glance.
            HStack(spacing: 7) {
                if store.workingCount > 1 {
                    HStack(spacing: 3) {
                        Text("\(store.workingCount)")
                            .font(Theme.label(Type.small)).foregroundColor(Theme.working)
                            .contentTransition(.numericText(value: Double(store.workingCount)))
                            .animation(Motion.value, value: store.workingCount)
                        if revealed {
                            Text("working").font(Theme.mono(Type.micro))
                                .foregroundColor(Theme.working.opacity(0.85))
                        }
                    }
                    .lineLimit(1)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.88).combined(with: .opacity))
                }
                if store.waitingCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 9)).foregroundColor(Theme.waiting)
                            // A bell that jumps on every new ask is the one animation a reader
                            // who asked for less motion cannot look away from.
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : store.waitingCount)
                        Text("\(store.waitingCount)")
                            .font(Theme.label(Type.small)).foregroundColor(Theme.waiting)
                            .contentTransition(.numericText(value: Double(store.waitingCount)))
                            .animation(Motion.value, value: store.waitingCount)
                        if revealed { Text("waiting").font(Theme.mono(Type.micro)).foregroundColor(Theme.waiting) }
                    }
                    .lineLimit(1)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.88).combined(with: .opacity))
                } else if store.blockedCount > 0 {
                    HStack(spacing: 3) {
                        Text("\(store.blockedCount)")
                            .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                        if revealed { Text("blocked").font(Theme.mono(Type.micro)).foregroundColor(Theme.faint) }
                    }
                    .lineLimit(1)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.88).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            // Presence bools only. Keyed on the counts, every digit tick would re-pop the chip;
            // numericText already handles digits and stays on Motion.value.
            .animation(reduceMotion ? nil : Motion.pop,
                       value: [store.workingCount > 1, store.waitingCount > 0,
                               store.blockedCount > 0])
            .frame(width: Self.sides(revealed: revealed, left: leftText, right: rightText).right,
                   alignment: .leading)
            .padding(.leading, Self.notchMargin)
            .clipped()
        }
    }
}

/// Dynamic-Island-style announcement: drops below the notch, holds, springs away.
struct PeekView: View {
    let session: String
    let title: String
    let message: String
    let needsInput: Bool

    var body: some View {
        HStack(spacing: 10) {
            // Same face as the row and the card: the toast is the agent speaking, so it
            // wears the agent's colour and says with its eyes what the glyph used to say.
            AgentAvatar(seed: session, size: 32, mood: needsInput ? .needsYou : .done)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.label(Type.title)).foregroundColor(Theme.text)
                    .lineLimit(1).truncationMode(.tail)
                Text(message).font(Theme.mono(Type.small)).foregroundColor(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("jump").font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
            Image(systemName: "arrow.up.forward").font(.system(size: 9)).foregroundColor(Theme.faint)
        }
        .padding(.horizontal, 14)
    }
}

/// The row's whole VoiceOver story, in its own modifier: chained inline onto a body this large
/// it defeats the type-checker, and the row's chips are all a tap away from something.
private struct RowVoice: ViewModifier {
    let row: AgentRow
    let label: String
    let value: String
    let onJump: () -> Void
    let onConsole: (() -> Void)?
    let onAnswer: (() -> Void)?
    let onPlan: (() -> Void)?

    func body(content: Content) -> some View {
        var v = AnyView(content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value))
        if row.canJump {
            v = AnyView(v
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Jumps to this session in \(row.terminal)")
                .accessibilityAction(.default, onJump))
        }
        // Named actions, not child elements: the row is one stop, so the chevron and the
        // answer/plan chips would otherwise be unreachable once the children are ignored.
        if let onAnswer { v = AnyView(v.accessibilityAction(named: "Answer question", onAnswer)) }
        if let onPlan { v = AnyView(v.accessibilityAction(named: "Review plan", onPlan)) }
        if let onConsole { v = AnyView(v.accessibilityAction(named: "Open console", onConsole)) }
        return v
    }
}

struct AgentRowView: View {
    static let height: CGFloat = 64

    let row: AgentRow
    let model: String?
    var onPlan: (() -> Void)? = nil
    /// Present when this row has a question still waiting. A card that timed out is otherwise
    /// unreachable: the user has no way of knowing the row will bring it back.
    var onAnswer: (() -> Void)? = nil
    /// Read this session's recent output without leaving the notch. The row's own chevron
    /// opens it — the console shows every call with what was sent, so nothing needs two doors.
    var onConsole: (() -> Void)? = nil
    let onJump: () -> Void
    @ViewState private var hover = false
    @ViewState private var glow: CGFloat = 0
    @ViewState private var played: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Observed, not read once: the Settings toggle has to land on rows already on screen.
    @ObservedObject private var prefs = Prefs.shared

    /// SEAM: a quota cap would OR its own flag in here, and every pixel below is already written.
    private var capWarn: Bool { prefs.contextCapWarn && row.contextCapped }

    /// "Claude · Fable 5 · Warp", with a ⇅ host prefix when the session is remote.
    private var identity: String {
        var parts: [String] = []
        if let host = row.agent.remoteHost {
            parts.append("⇅ " + (host.split(separator: ".").first.map(String.init) ?? host))
        }
        parts.append(row.agent.vendor.label)
        // "Opus 5 (1M context)" pushed the terminal name off the end of the chip. The variant
        // is not what you are scanning for; which window it lives in is.
        if let m = model, row.agent.vendor == .claude {
            parts.append(m.prefix(while: { $0 != "(" }).trimmingCharacters(in: .whitespaces))
        }
        parts.append(row.terminal)
        return parts.joined(separator: " · ")
    }

    /// What the agent has actually been doing, newest first. The intent is the headline and
    /// the output is evidence — leading with commands would be unreadable, since most of them
    /// are shell noise and a good share of the output is minified source.


    /// Reduce Motion keeps the wash and drops the fade. Age-gated rather than trusting the
    /// stamp to be pruned: the next prune can be a collapsed 180s refresh away, and a wash that
    /// outlives its beat by three minutes is worse than no wash.
    private var finished: CGFloat {
        guard let at = row.finishedAt else { return 0 }
        guard reduceMotion else { return glow }
        return Date().timeIntervalSince(at) < Self.beatFor ? 1 : 0
    }

    private static let beatFor: TimeInterval = 0.9

    /// One-shot, once per stamp. `onAppear` also calls this so a finish that happened while the
    /// panel was closed still lands — which means the same stamp can arrive twice.
    private func beat(_ at: Date?) {
        guard let at, at != played, Date().timeIntervalSince(at) < Self.beatFor,
              !reduceMotion else { return }
        played = at
        glow = 1
        withAnimation(Motion.settle) { glow = 0 }
    }

    private var tint: Color {
        if row.waiting { return Theme.waiting }
        if row.isWorking { return Theme.working }
        if row.agent.phase == "failed" { return Theme.failed }
        if row.dormantBlocked { return Theme.muted }
        return Theme.idle
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                AgentAvatar(seed: row.agent.sessionId, size: 34, mood: row.mood, hovered: hover)
                if row.isWorking { ActivityBars(color: tint, height: 9, active: true) }
                else { Dot(color: tint, size: 5, pulse: row.waiting) }
            }
            .frame(width: 22)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let onConsole {
                        // Its own hit target: clicking the row still jumps, exactly as before.
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Theme.faint)
                            .frame(width: 11, height: 14)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onConsole)
                    }
                    // project · title, the way the reference reads: context then subject.
                    Text(row.agent.project).font(Theme.label(Type.title)).foregroundColor(Theme.text)
                    Text("·").foregroundColor(Theme.faint)
                    // The name is what people scan for, so it comes first and the branch gives way.
                    Text(row.displayName)
                        .font(Theme.label(Type.title)).foregroundColor(Theme.text)
                        .lineLimit(1).truncationMode(.tail)
                        .layoutPriority(1)
                    if let g = row.git { chip(g.chip, Theme.muted) }
                    Spacer(minLength: 6)
                    // One quiet identity cluster instead of three capsules: what a row IS
                    // never demands action, so it never earns three separate shapes.
                    chip(identity, row.agent.remoteHost != nil ? Theme.amber : Theme.muted)
                    if let onAnswer {
                        HStack(spacing: 3) {
                            Image(systemName: "questionmark.bubble.fill").font(.system(size: 10))
                            Text("answer").font(Theme.mono(Type.micro))
                        }
                        .foregroundColor(Theme.waiting)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Capsule().fill(Theme.waiting.opacity(0.14)))
                        .contentShape(Capsule())
                        .onTapGesture(perform: onAnswer)
                    }
                    if let onPlan {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.plaintext").font(.system(size: 10))
                            Text("plan").font(Theme.mono(Type.micro))
                        }
                        .foregroundColor(Theme.working)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Capsule().fill(Theme.working.opacity(0.12)))
                        .contentShape(Capsule())
                        .onTapGesture(perform: onPlan)
                    }
                    if let t = row.tasks {
                        HStack(spacing: 3) {
                            Image(systemName: t.blocked ? "exclamationmark.circle" : "checklist")
                                .font(.system(size: 10))
                            Text(t.label).font(Theme.mono(Type.micro))
                        }
                        .foregroundColor(t.blocked ? Theme.failed : Theme.muted)
                    }
                    if let c = row.contextPct {
                        // Showing this only past 60% made it an alarm. A gauge you can watch
                        // fill is what lets you finish a thought before the compact lands;
                        // the colour still does the escalating, so quiet until it matters.
                        HStack(spacing: 3) {
                            ContextRing(pct: c)
                            Text("\(c)%").font(Theme.mono(Type.micro))
                        }
                        .foregroundColor(c >= 90 ? Theme.failed : c >= 75 ? Theme.amber : Theme.muted)
                        // The ring is a gauge you watch; the cap is a line you asked to be told
                        // about, so it says the word rather than only shading the same ring.
                        if capWarn {
                            HStack(spacing: 3) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9))
                                Text("near full").font(Theme.mono(Type.micro))
                            }
                            .foregroundColor(Theme.amber)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.amber.opacity(0.14)))
                            .help("context is past \(Prefs.contextCapPct)% \u{2014} wind this task up before auto-compaction")
                        }
                    }
                    Text(row.ago).font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                    Image(systemName: row.isBackground
                          ? "arrow.down.right.and.arrow.up.left.circle" : "arrow.up.forward.app.fill")
                        .font(.system(size: 10.5)).foregroundColor(hover ? tint : Theme.faint)
                }

                if let p = row.lastPrompt, !p.isEmpty {
                    Text("You: \(p)")
                        .font(Theme.mono(Type.small)).foregroundColor(Theme.muted)
                        .lineLimit(1).truncationMode(.tail)
                }

                // Tool name reads as a link, argument stays quiet — the reference's "Bash cargo test".
                HStack(spacing: 5) {
                    if let why = row.died {
                        Image(systemName: "xmark.octagon.fill")
                            .font(.system(size: 10)).foregroundColor(Theme.failed)
                        Text("died · \(why)").font(Theme.mono(Type.small)).foregroundColor(Theme.failed)
                    } else if let t = row.tool {
                        Text(t).font(Theme.mono(Type.small)).foregroundColor(Theme.tool)
                    }
                    if row.dormantBlocked, let q = row.blockedQuestion {
                        Image(systemName: "pause.circle")
                            .font(.system(size: 10)).foregroundColor(Theme.faint)
                        Text("blocked · \(q)")
                            .font(Theme.mono(Type.small)).foregroundColor(Theme.muted)
                            .lineLimit(1).truncationMode(.tail)
                    } else if row.died == nil {
                        Text(row.tasks?.current
                             ?? row.activity
                             ?? (row.waiting ? "waiting for your input"
                                 : row.isWorking ? "working"
                                 : row.justCompleted ? "completed" : "idle"))  // never raw phase
                            .font(Theme.mono(Type.small))
                            // Weight, not hue: the palette keeps its three semantic colours.
                            .foregroundColor(row.waiting ? Theme.waiting
                                             : row.justCompleted ? Theme.muted : Theme.faint)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        // Rows are a fixed height so the panel can size itself exactly; centring splits the
        // slack of a two-line row instead of pooling it all under the text as a gap.
        .frame(height: AgentRowView.height, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hover && row.canJump ? Theme.raised : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.raised.opacity(finished))
                )
        )
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .onAppear { beat(row.finishedAt) }
        .onChange(of: row.finishedAt) { _, at in beat(at) }
        .onTapGesture { if row.canJump { onJump() } }
        .help(row.agent.pidTakenBySibling
              ? "Another chat in this folder owns the running process, so this row cannot jump "
                + "to a tab of its own — open the newest one instead"
              : row.isBackground ? "Background session — opens a tab, attach command copied"
              : row.precise ? "Jump to this session in \(row.terminal)"
              : "Raise \(row.terminal) — it exposes no per-tab focus API")
        // One announcement per row: read as nine separate elements, a glanceable row becomes
        // nine swipes, and the chips only mean anything next to the name they qualify.
        .modifier(RowVoice(row: row, label: a11yLabel, value: a11yValue,
                           onJump: onJump, onConsole: onConsole,
                           onAnswer: onAnswer, onPlan: onPlan))
    }

    /// Who this row is. Kept to identity so the status can change without re-reading the name.
    private var a11yLabel: String {
        var s = "\(row.agent.project), \(row.displayName)"
        if let g = row.git { s += ", branch \(g.chip)" }
        return s + ", \(identity)"
    }

    /// What it is doing, in the order the eye takes the row: state, then the detail, then age.
    private var a11yValue: String {
        var parts: [String] = []
        if let why = row.died { parts.append("died, \(why)") }
        else if row.waiting { parts.append("waiting for your input") }
        else if row.isWorking { parts.append("working") }
        else if row.justCompleted { parts.append("completed") }
        else { parts.append("idle") }
        if row.dormantBlocked, let q = row.blockedQuestion { parts.append("blocked, \(q)") }
        else if let t = row.tasks?.current ?? row.activity { parts.append(t) }
        if let t = row.tool { parts.append("running \(t)") }
        if let c = row.contextPct { parts.append("context \(c) percent\(capWarn ? ", near full" : "")") }
        if let p = row.lastPrompt, !p.isEmpty { parts.append("you said, \(p)") }
        parts.append(row.ago)
        return parts.joined(separator: ", ")
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(Theme.mono(Type.micro)).foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color.opacity(0.13)))
            .lineLimit(1)
    }
}

struct PanelView: View {
    static let width: CGFloat = 640
    static let visibleRows: CGFloat = 3
    static let headerHeight: CGFloat = 40

    static let rowGap: CGFloat = 5
    /// Height of the scrolling area: exactly N rows and the gaps between them, nothing partial.
    static let listPadding: CGFloat = 8
    /// Must match the stack's padding exactly, or the last row is clipped by the difference and
    /// the list scrolls by a sliver that reads as a partial row.
    static var listHeight: CGFloat {
        visibleRows * AgentRowView.height + (visibleRows - 1) * rowGap + 2 * listPadding
    }
    /// The limits live along the bottom, out of the header's scramble and off the bar entirely.
    static let footerHeight: CGFloat = 30
    static var height: CGFloat { headerHeight + 1 + listHeight + 1 + footerHeight }
    @ObservedObject var store: AgentStore
    @ObservedObject var status: StatusStore
    // A stranger's first open is the one that decides whether they keep it. The mode itself
    // lives on the Island: this view is rebuilt on every collapse, so holding it here reset
    // the reader to the welcome screen every time they hovered away and back.
    @ObservedObject var island: Island
    private var mode: PanelMode {
        get { island.panelMode }
        nonmutating set { island.panelMode = newValue }
    }
    @ViewState private var hooksReady = Setup.hooksInstalled()
    @ViewState private var installing = false
    @ViewState private var showAllIdle = false
    /// Flip on appear so each row can take a delayed shell spring instead of landing together.
    @ViewState private var rowsLanded = false
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A week of finished sessions buried the handful that are live: 44 rows on first open, 23
    /// of them with no process left. Everything that is running, blocked or wants an answer is
    /// always here; only the stopped tail is folded, and one tap unfolds it.
    static let idleTail = 6
    private var visibleRows: [AgentRow] {
        if showAllIdle { return store.rows }
        var idle = 0
        return store.rows.filter { r in
            guard r.agent.pid == nil, AgentStore.tier(r) == 3 else { return true }
            idle += 1
            return idle <= Self.idleTail
        }
    }

    /// Settings are a panel mode like the others, so there is one way in and one way back.
    private var gearChip: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 9)).foregroundColor(Theme.muted)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Capsule().fill(Theme.raised))
            .contentShape(Capsule())
            .onTapGesture {
                withAnimation(Motion.shell) {
                    if case .settings = mode { mode = .sessions } else { mode = .settings }
                }
            }
            .help("settings")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                agentPicker
                Spacer()
                if !hooksReady {
                    HStack(spacing: 4) {
                        Image(systemName: installing ? "hourglass" : "wand.and.stars")
                            .font(.system(size: 10))
                        Text(installing ? "setting up…" : "set up hooks")
                            .font(Theme.mono(Type.small))
                    }
                    .foregroundColor(Theme.amber)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.amber.opacity(0.12)))
                    .contentShape(Capsule())
                    .onTapGesture {
                        guard !installing else { return }
                        installing = true
                        Setup.install { ok in installing = false; hooksReady = ok }
                    }
                }
                gearChip
                costChip
                if store.workingCount > 0 { pill("\(store.workingCount) working", Theme.working) }
                if store.waitingCount > 0 { pill("\(store.waitingCount) waiting", Theme.waiting) }
                if store.blockedCount > 0 { pill("\(store.blockedCount) blocked", Theme.faint) }
                // Amber is reserved for pressure against a limit (Theme.swift), which is exactly
                // what this is — and the per-row ring says which session it is.
                if store.cappedCount > 0 {
                    pill("\(store.cappedCount) near full", Theme.amber)
                }
                Text("\(store.rows.count)").font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
            }
            .padding(.horizontal, 14)
            .frame(height: PanelView.headerHeight)

            Rectangle().fill(Theme.hairline).frame(height: 0.7)

            if case .welcome = mode {
                WelcomeView { Prefs.shared.seenWelcome = true; withAnimation(Motion.content) { mode = .sessions } }
                    .frame(height: PanelView.listHeight)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else if case .settings = mode {
                SettingsView { back() }
                    .frame(height: PanelView.listHeight)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else if case .costs = mode {
                CostsView(table: store.costTable, scanned: store.costsScanned) { back() }
                    .frame(height: PanelView.listHeight)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else if case .plan(let session, let title) = mode {
                PlanReader(title: title,
                           markdown: store.hooks.plans[session]?.markdown ?? "plan no longer available") {
                    back()
                }
                .frame(height: PanelView.listHeight)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else if store.rows.isEmpty {
                VStack(spacing: 5) {
                    // An app that has never refreshed and one with nothing to show used to look
                    // identical, which is how a silent failure reads as an empty desk.
                    Text(store.hasRefreshed ? "No sessions" : "Looking for agents…")
                        .font(Theme.name(Type.title)).foregroundColor(Theme.muted)
                    Text(store.hasRefreshed
                         ? "start one with `claude`, `codex` or `cursor-agent`"
                         : "reading Claude Code, Codex and Cursor")
                        .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                    if !hooksReady {
                        Text("live events and approvals need hooks — one click, backed up first")
                            .font(Theme.mono(Type.small)).foregroundColor(Theme.amber)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    // Not lazy: measuring rows for the first time while the shell is mid-spring
                    // is a stutter, and the stopped-session fold already caps what is here.
                    VStack(spacing: PanelView.rowGap) {
                        ForEach(Git.grouped(visibleRows) { prefs.groupByProject ? $0.projectKey : "" },
                                id: \.key) { group in
                            if prefs.groupByProject {
                                Text("\(Self.projectName(group.key)) · \(group.items.count)")
                                    .font(Theme.mono(Type.micro)).foregroundColor(Theme.faint)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 6).padding(.top, 2)
                            }
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { i, row in
                                rowView(row)
                                    .opacity(rowsLanded || reduceMotion ? 1 : 0)
                                    .animation(
                                        Motion.shell.delay(reduceMotion ? 0 : min(Double(i) * 0.04, 0.24)),
                                        value: rowsLanded)
                            }
                        }
                        if !showAllIdle, store.rows.count > visibleRows.count {
                            Text("\(store.rows.count - visibleRows.count) more stopped sessions")
                                .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 6).padding(.vertical, 4)
                                .contentShape(Rectangle())
                                .onTapGesture { withAnimation(Motion.shell) { showAllIdle = true } }
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, PanelView.listPadding)
                    .onAppear { rowsLanded = true }
                }
                .frame(height: PanelView.listHeight)
                .scrollIndicators(.never)
                .clipped()
            }

            Rectangle().fill(Theme.hairline).frame(height: 0.7)
            limitsFooter
        }
        .frame(width: PanelView.width, height: PanelView.height)
    }

    private func rowView(_ row: AgentRow) -> some View {
        AgentRowView(row: row, model: row.status?.model ?? status.quota.model,
                     onPlan: store.hooks.plans[row.agent.sessionId].map { _ in
                         { withAnimation(Motion.shell) {
                               mode = .plan(session: row.agent.sessionId,
                                            title: row.displayName)
                           } }
                     },
                     // A card that timed out is otherwise unreachable.
                     onAnswer: store.hooks.pendingQuestions[row.agent.sessionId]
                         .flatMap { q -> (() -> Void)? in
                             guard q.deadline > Date() else { return nil }
                             return { _ = store.onRowActivate?(row) }
                         },
                     onConsole: row.agent.vendor == .claude
                         ? { store.onOpenConsole?(row.agent.sessionId) } : nil)
                     { store.jump(row) }
    }

    private static func projectName(_ key: String) -> String {
        let name = (key as NSString).lastPathComponent
        return name.isEmpty ? "—" : name
    }

    /// What is left, along the bottom. It used to be wedged into the header between the picker
    /// and the chips, and repeated on the bar where it cost more width than it was worth; down
    /// here there is room to say when each window refills, which the bar never had.
    private var limitsFooter: some View {
        let q = quota(for: store.effectiveVendor)
        return HStack(spacing: 7) {
            if q.fiveHourPct == nil && q.sevenDayPct == nil {
                Text("\(store.effectiveVendor.label) publishes no limits")
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
            } else {
                window("5h", q.fiveHourPct, q.fiveHourResets)
                if store.effectiveVendor == .claude,
                   let r = status.quota.burnPerHour, r >= 0.1 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 10)).foregroundColor(burnTint)
                        Text(Quota.rate(r)).font(Theme.mono(Type.small)).foregroundColor(burnTint)
                        if let e = status.quota.exhaustsIn, e < 24 * 3600 {
                            Text("· full in \(Quota.short(e))")
                                .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                        }
                    }
                }
                Text("|").font(Theme.mono(Type.small)).foregroundColor(Theme.hairline)
                window("7d", q.sevenDayPct, q.sevenDayResets)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: PanelView.footerHeight)
    }

    /// Burn is only alarming when it would exhaust the window before it resets.
    private var burnTint: Color {
        guard let e = status.quota.exhaustsIn,
              let resets = status.quota.fiveHourResets else { return Theme.muted }
        return e < resets.timeIntervalSinceNow ? Theme.failed : Theme.muted
    }

    /// "5h 23% 4h36m" — label, pressure, and when it clears.
    private func window(_ label: String, _ pct: Int?, _ resets: Date?) -> some View {
        HStack(spacing: 4) {
            Text(label).font(Theme.label(Type.body)).foregroundColor(Theme.text)
            // What is LEFT, and it says so. A bare "11%" next to a clock reads as readily as
            // "11% used" as "11% left", and those mean opposite things. The tint still keys on
            // the consumed figure, so red still means nearly gone.
            // Dimmed when the window it belongs to is stale: the number is only as fresh as
            // the reset time beside it, and a bright figure claims otherwise.
            Text(pct.map { "\(max(0, 100 - $0))% left" } ?? "—")
                .font(Theme.label(Type.body))
                .foregroundColor(Quota.isStale(resets) ? Theme.faint : Quota.tint(pct))
            Text(Quota.remaining(resets)).font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
        }
    }

    /// Tap to move to the next agent you actually run. One control, no settings pane: the
    /// header then reports that agent's windows and that agent's spend.
    private var agentPicker: some View {
        let v = store.effectiveVendor
        let many = store.vendorsPresent.count > 1
        return HStack(spacing: 4) {
            Image(systemName: "bolt.horizontal.fill")
                .font(.system(size: 9)).foregroundColor(Theme.agentTint)
            Text(v.label).font(Theme.label(Type.body)).foregroundColor(Theme.text)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)   // never wrap the name
                .contentTransition(.opacity)
            if many {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9)).foregroundColor(Theme.faint)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(Theme.raised))
        .contentShape(Capsule())
        // The names differ in width, so the pill has to resize on the same curve the label
        // crossfades on or the two read as separate events.
        .animation(Motion.content, value: v)
        .contentShape(Capsule())
        .onTapGesture { withAnimation(Motion.content) { store.cycleVendor() } }
    }

    /// The selected agent's own limits. Claude reports through its status line, Codex in its
    /// rollout stream, Cursor not at all.
    private func quota(for v: Vendor) -> Quota {
        switch v {
        case .claude: return status.quota
        case .codex:  return CodexSource.quota
        case .cursor, .gemini, .opencode: return Quota()
        }
    }

    private func back() {
        // Settings' "What each agent can do" clears the flag rather than knowing about panel
        // modes, so this is where asking again turns into showing it again.
        withAnimation(Motion.shell) { mode = Prefs.shared.seenWelcome ? .sessions : .welcome }
    }

    private var costChip: some View {
        let today = Costs.spend(Costs.today(store.costTable), for: store.effectiveVendor)
        return HStack(spacing: 3) {
            Image(systemName: "dollarsign.circle").font(.system(size: 10))
            Text(store.costTable.isEmpty ? "cost" : Costs.dollars(today))
                .font(Theme.mono(Type.small))
        }
        .foregroundColor(Theme.muted)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(Theme.raised))
        .contentShape(Capsule())
        .onTapGesture {
            withAnimation(Motion.shell) {
                if case .costs = mode { mode = .sessions } else { mode = .costs }
            }
            if case .costs = mode { store.refreshCosts() }
        }
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(Theme.label(Type.small)).foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}


/// A blocked tool call, answerable without leaving the notch.
struct ApprovalCard: View {
    let approval: Approval
    let agentName: String
    var context: ApprovalContext? = nil
    var onExpand: (() -> Void)? = nil
    let onAllow: () -> Void
    var onAlways: (() -> Void)? = nil
    let onDeny: () -> Void
    var onChat: (() -> Void)? = nil
    /// Non-nil only while this card's note field is open; the text and its submit live with the
    /// island so the field survives the re-renders a typed character causes.
    var noteOpen: Bool = false
    var note: String = ""
    var onNote: ((String) -> Void)? = nil
    var onBeginNote: (() -> Void)? = nil
    var onDenyWithNote: (() -> Void)? = nil
    @ViewState private var hoverAllow = false
    @ViewState private var hoverChat = false
    @ViewState private var hoverAlways = false
    @ViewState private var hoverDeny = false
    @ViewState private var hoverNote = false
    @FocusState private var writingNote: Bool
    /// Capped like the question composer's field so a long reason scrolls inside the card
    /// instead of growing it past the shell the card is bottom-aligned in.
    static let noteLines = 3

    /// What the open "why" row costs the shell: `noteLines` of Type.small plus the block's own
    /// 6+6 vertical padding and the 6 above it. `approvalSize` must add this or the field's
    /// last lines push the header, and the Deny button with it, off the top.
    static let noteHeight: CGFloat = CGFloat(noteLines) * 15 + 18

    /// Extra height the compact shell reserves for the edit summary + up to three preview rows
    /// so the card does not outgrow what `Island.approvalSize` already sized for.
    static func summaryHeight(_ a: Approval) -> CGFloat {
        guard let edit = a.edit else { return 0 }
        return 18 + CGFloat(EditDiff.preview(edit, limit: 3).count) * 14
    }

    /// The compact card's diff. Drawn only when there is no plan or context panel, which both
    /// bring their own scroll region and size the shell for it — `approvalSize` reserves room
    /// for exactly these rows, so anything added here has to be counted in `summaryHeight`.
    @ViewBuilder private var editSummary: some View {
        if let edit = approval.edit, approval.plan == nil, context == nil {
            let c = EditDiff.counts(edit)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(edit.fileName)
                        .font(Theme.mono(Type.micro)).foregroundColor(Theme.muted)
                        .lineLimit(1).truncationMode(.middle)
                    Text("-\(c.removed)").font(Theme.mono(Type.micro)).foregroundColor(Theme.failed)
                    Text("+\(c.added)").font(Theme.mono(Type.micro)).foregroundColor(Theme.working)
                    Spacer(minLength: 0)
                }
                .frame(height: 18)
                ForEach(EditDiff.preview(edit, limit: 3)) { line in
                    HStack(spacing: 4) {
                        // The sign carries the meaning for anyone who cannot see the colour,
                        // and it is what a diff reader's eye already looks for.
                        Text(line.kind == .added ? "+" : "-")
                            .font(Theme.mono(Type.micro))
                            .foregroundColor(line.kind == .added ? Theme.working : Theme.failed)
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(Theme.mono(Type.micro)).foregroundColor(Theme.muted)
                            .lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 14)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Truncated to one line each on screen, so VoiceOver reads the counts rather than
            // three clipped fragments nobody can act on.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Edits \(edit.fileName)")
            .accessibilityValue("\(c.removed) lines removed, \(c.added) added")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            editSummary
            // Sits under the buttons rather than above them: the card is bottom-aligned, so
            // anything that grows above Allow and Deny pushes them off the top of the shell.
            if noteOpen {
                HStack(spacing: 8) {
                    Text("why")
                        .font(Theme.mono(Type.micro)).foregroundColor(Theme.faint).kerning(0.8)
                    TextField("", text: Binding(get: { note }, set: { onNote?($0) }), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(Theme.mono(Type.small)).foregroundColor(Theme.text)
                        .lineLimit(1...Self.noteLines)
                        .focused($writingNote)
                        .onAppear { writingNote = true }
                        .onSubmit { onDenyWithNote?() }
                        .accessibilityLabel("Reason for denying")
                    Text("⏎ to deny")
                        .font(Theme.label(Type.micro)).foregroundColor(Theme.faint)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.failed.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Theme.failed.opacity(0.28)))
                .padding(.horizontal, 14).padding(.top, 6)
            }
            // The exact rule is on screen before the button is, so nobody saves one unseen.
            if let rule = approval.rule, onAlways != nil {
                Text("always allow saves: \(rule.preview)")
                    .font(Theme.mono(Type.micro)).foregroundColor(hoverAlways ? Theme.text : Theme.faint)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 14).padding(.top, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Truncated on screen; the rule is the whole point of the Always button.
                    .accessibilityLabel("Always allow would save the rule")
                    .accessibilityValue(rule.preview)
            }
            // A plan is reviewed where it is approved — switching to the terminal to read it
            // defeats the point of answering from the notch.
            if let plan = approval.plan {
                Rectangle().fill(Theme.hairline).frame(height: 0.7).padding(.top, 8)
                ScrollView {
                    MarkdownLite(text: plan)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let ctx = context {
                Rectangle().fill(Theme.hairline).frame(height: 0.7).padding(.top, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !ctx.risks.isEmpty {
                            HStack(spacing: 5) {
                                ForEach(ctx.risks, id: \.self) { r in
                                    Text(r).font(Theme.mono(Type.micro))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().fill(Theme.failed.opacity(0.14)))
                                        .foregroundColor(Theme.failed)
                                }
                            }
                            // Red capsules are the warning; without the word "risk" the colour
                            // is the only thing carrying it, and that reaches nobody here.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Risks")
                            .accessibilityValue(ctx.risks.joined(separator: ", "))
                        }
                        if let why = ctx.why {
                            section("WHY — the agent's last words") {
                                MarkdownLite(text: String(why.suffix(900)))
                            }
                        }
                        if let full = approval.fullInput {
                            section("THE FULL ASK") {
                                Text(full).font(Theme.mono(Type.small)).foregroundColor(Theme.muted)
                                    .textSelection(.enabled)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.raised))
                            }
                        }
                        if !ctx.trail.isEmpty {
                            section("RECENT ACTIVITY") {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(ctx.trail.enumerated()), id: \.offset) { _, t in
                                        Text(t).font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private func section(_ title: String,
                                      @ViewBuilder _ body: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.mono(Type.micro)).foregroundColor(Theme.faint).kerning(0.8)
            body()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            // The agent's own face, asking. A generic glyph said "something needs you"; this
            // says which one, in the same colour its row carries.
            AgentAvatar(seed: approval.session, size: 36, mood: .needsYou)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agentName).font(Theme.label(Type.title)).foregroundColor(Theme.text).lineLimit(1)
                    Text(approval.tool)
                        .font(Theme.mono(Type.micro)).foregroundColor(Theme.waiting)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Capsule().fill(Theme.waiting.opacity(0.14)))
                }
                Text(approval.detail)
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            // The ask is one sentence, not three elements — and the detail is truncated on
            // screen, so VoiceOver reads the whole thing where the eye cannot.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(agentName) is asking to run \(approval.tool)")
            .accessibilityValue(approval.detail)
            Spacer(minLength: 8)
            if approval.plan == nil, context == nil, let onExpand {
                Text("context ⌘⌥E")
                    .font(Theme.label(Type.body)).foregroundColor(Theme.muted)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.raised))
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onExpand)
                    .accessibilityLabel("Show context")
                    .accessibilityHint("Command Option E. Reads why the agent is asking")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, onExpand)
            }
            // The chat's own prompt has choices the card lacks (auto-accept edits, keep planning with feedback).
            if approval.plan != nil, let onChat {
                button("Chat ⌘⌥J", Theme.muted, hoverChat, onChat) { hoverChat = $0 }
            }
            if !noteOpen, onBeginNote != nil {
                Text("note")
                    .font(Theme.label(Type.body)).foregroundColor(hoverNote ? Theme.bg : Theme.muted)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hoverNote ? Theme.muted : Theme.raised))
                    .contentShape(Rectangle())
                    .onHover { h in withAnimation(Motion.hover) { hoverNote = h } }
                    .onTapGesture { onBeginNote?() }
                    .accessibilityLabel("Deny with a reason")
                    .accessibilityAddTraits(.isButton)
            }
            button("Deny ⌘⌥D", Theme.failed, hoverDeny, onDeny) { hoverDeny = $0 }
            if approval.rule != nil, let onAlways {
                button("Always ⌘⌥⇧A", Theme.working, hoverAlways, onAlways) { hoverAlways = $0 }
            }
            button(approval.plan != nil ? "Approve plan ⌘⌥A" : "Allow ⌘⌥A",
                   Theme.working, hoverAllow, onAllow) { hoverAllow = $0 }
        }
        .padding(.horizontal, 14)
    }

    private func button(_ title: String, _ tint: Color, _ hot: Bool,
                        _ act: @escaping () -> Void,
                        _ hover: @escaping (Bool) -> Void) -> some View {
        Text(title)
            .font(Theme.label(Type.body))
            .foregroundColor(hot ? Theme.bg : tint)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hot ? tint : tint.opacity(0.14)))
            .contentShape(Rectangle())
            .onHover { h in withAnimation(Motion.hover) { hover(h) } }
            .onTapGesture(perform: act)
            // The chord in the title is read as symbol soup; it belongs in the hint, not the name.
            .accessibilityLabel(Self.spoken(title).name)
            .accessibilityHint(Self.spoken(title).chord)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, act)
    }

    /// "Deny ⌘⌥D" → ("Deny", "Command Option D"). The glyphs are the only thing a reader
    /// cannot sound out, and they are the part that is not the button's name.
    static func spoken(_ title: String) -> (name: String, chord: String) {
        let parts = title.split(separator: " ")
        guard let last = parts.last, last.contains("⌘") || last.contains("⌥") else {
            return (title, "")
        }
        let words = ["⌘": "Command ", "⌥": "Option ", "⇧": "Shift ", "⌃": "Control "]
        let chord = last.map { words[String($0)] ?? String($0) }.joined()
        return (parts.dropLast().joined(separator: " "), chord.trimmingCharacters(in: .whitespaces))
    }
}

/// One option, spoken. Its own modifier for the same reason as the row's: inline, the chain
/// pushes an already-large body past what the type-checker will finish.
private struct OptionVoice: ViewModifier {
    let index: Int
    let label: String
    let value: String
    let chosen: Bool
    let multi: Bool
    let handedOver: Bool
    let onPick: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Option \(index + 1), \(label)")
            .accessibilityValue(value)
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(handedOver ? "The chat owns this question now"
                               : multi ? "Toggles this choice" : "Chooses this answer")
            .accessibilityAction(.default, onPick)
    }
}

/// The free-text row speaks as one button only while it is at rest; once typing starts the
/// TextField inside owns the element, or the text cursor goes with the grouping.
private struct ComposeVoice: ViewModifier {
    let typing: Bool
    let typed: String
    let onBeginType: () -> Void

    func body(content: Content) -> some View {
        if typing { content } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Type your own answer")
                .accessibilityValue(typed.isEmpty ? "empty" : typed)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens a field for an answer of your own")
                .accessibilityAction(.default, onBeginType)
        }
    }
}

/// A blocked question, answerable in one click.
struct QuestionCard: View {
    let question: Question
    let agentName: String
    /// Which of the ask's questions is on screen, and what has been chosen so far.
    let step: Int
    let picks: [String: [String]]
    /// Free text stands in for a pick; the card treats either as an answer.
    let typed: [String: String]
    let typingFor: String?
    let allAnswered: Bool
    /// The hook has gone and Claude is asking in the chat; this card is a copy, not a way in.
    let handedOver: Bool
    /// When the grace last reset, and how long it runs. The card counts down from these and
    /// resets whenever an interaction pushes graceBase forward.
    let graceBase: Date
    let graceLength: TimeInterval
    let onPick: (String) -> Void
    let onType: (String) -> Void
    let onBeginType: () -> Void
    let onConfirm: () -> Void
    let onSubmit: () -> Void
    let onStep: (Int) -> Void
    /// Leave the card and land in the session's own terminal, question still pending.
    let onJump: () -> Void
    /// A plain-language read of this question, once it has been asked for.
    let explanation: String?
    let explaining: Bool
    let onExplain: () -> Void
    @ViewState private var hot: String?
    @FocusState private var writing: Bool

    private var item: QuestionItem { question.items[min(step, question.items.count - 1)] }
    private var chosen: [String] { picks[item.text] ?? [] }
    private var text: String { typed[item.text] ?? "" }
    private var typing: Bool { typingFor == item.text }
    private var answered: Bool { !chosen.isEmpty || !text.trimmingCharacters(in: .whitespaces).isEmpty }
    private func done(_ i: Int) -> Bool {
        let q = question.items[i]
        return !(picks[q.text] ?? []).isEmpty
            || !(typed[q.text] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }
    private var doneCount: Int { question.items.indices.filter(done).count }
    private var isLast: Bool { step == question.items.count - 1 }
    /// The focused option decides what the preview shows; hover wins, else the first choice.
    private var focused: QuestionOption? {
        item.options.first { $0.label == hot } ?? item.options.first { chosen.contains($0.label) }
            ?? item.options.first
    }
    /// Decided by the question, not by whichever row the cursor is over. Per-option, crossing
    /// the gap between two options cleared `hot`, dropped the pane, and snapped the card 230pt
    /// narrower — then back on the next row. That oscillation is the flake in the recording,
    /// and it also matches the tool's own contract: any option with a preview puts the whole
    /// question in the side-by-side layout.
    private var showsPreview: Bool { item.options.contains { !$0.preview.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            // Only the options scroll. Four long options overran the card, and what fell off
            // the bottom was the free-text box and the submit button — so a question you could
            // read was one you could not answer. The controls stay put; the reading scrolls.
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    if explaining || explanation != nil { explainer }
                    HStack(alignment: .top, spacing: 0) {
                        options
                        if showsPreview { preview }
                    }
                }
            }
            if !handedOver { other.padding(.horizontal, 16) }
            footer
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - parts

    private var header: some View {
        HStack(spacing: 8) {
            AgentAvatar(seed: question.session, size: 30, mood: .confused)
            // Which session is asking, before what it is asking.
            if let p = question.project, p != agentName {
                Text(p).font(Theme.label(Type.title)).foregroundColor(Theme.text).lineLimit(1)
                Text("·").font(Theme.label(Type.title)).foregroundColor(Theme.faint)
            }
            Text(agentName).font(Theme.label(Type.title)).foregroundColor(Theme.muted)
                .lineLimit(1).truncationMode(.tail).layoutPriority(-1)
            if !item.header.isEmpty {
                Text(item.header)
                    .font(Theme.mono(Type.micro)).foregroundColor(Theme.waiting)
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(Capsule().fill(Theme.waiting.opacity(0.14)))
                    .accessibilityLabel("Topic, \(item.header)")
            }
            Spacer(minLength: 6)
            // Not every ask is legible to the person being asked. This costs a headless call of
            // its own, so it is a button rather than something the card does on its own.
            if explanation == nil {
                HStack(spacing: 3) {
                    Image(systemName: explaining ? "hourglass" : "lightbulb")
                        .font(.system(size: 9, weight: .bold))
                    Text(explaining ? "explaining…" : "explain").font(Theme.mono(Type.micro))
                }
                .foregroundColor(explaining ? Theme.faint : Theme.amber)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().stroke(explaining ? Theme.hairline
                                             : Theme.amber.opacity(0.4)))
                .fixedSize()
                .contentShape(Capsule())
                .onTapGesture { if !explaining { onExplain() } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(explaining ? "Explaining this question" : "Explain this question")
                .accessibilityAddTraits(explaining ? [] : .isButton)
                .accessibilityHint(explaining ? "" : "Asks a fresh agent to put the question in plain words")
                .accessibilityAction(.default) { if !explaining { onExplain() } }
            }
            if explaining {
                // Counting down while the reader waits to be told what the question means reads
                // as a deadline they are losing. The wait is held open, so say so instead.
                HStack(spacing: 3) {
                    Image(systemName: "pause.circle").font(.system(size: 10))
                    Text("held").font(Theme.mono(Type.small))
                }
                .foregroundColor(Theme.faint)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Timer held while the explanation is fetched")
            } else if !handedOver {
                // Time left before the question hands to the chat. Any interaction resets it;
                // let it run out and the card becomes a read-only copy of the chat picker.
                TimelineView(.periodic(from: graceBase, by: 1)) { ctx in
                    let left = max(0, Int((graceBase.addingTimeInterval(graceLength))
                        .timeIntervalSince(ctx.date).rounded(.up)))
                    HStack(spacing: 3) {
                        Image(systemName: "timer").font(.system(size: 10))
                        Text("\(left)s").font(Theme.mono(Type.small)).monospacedDigit()
                    }
                    .foregroundColor(left <= 10 ? Theme.amber : Theme.faint)
                    // Labelled but deliberately not a live region: this ticks every second, and
                    // announcing each tick would talk over the question being read.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Time left before this hands to the chat")
                    .accessibilityValue("\(left) seconds")
                }
            }
            // How many questions there are, before you answer the first one.
            if question.items.count > 1 {
                HStack(spacing: 5) {
                    // Each pip is a way in: reading all four before answering any should not
                    // require knowing a chord exists.
                    HStack(spacing: 3) {
                        ForEach(0..<question.items.count, id: \.self) { i in
                            Circle()
                                .fill(done(i) ? Theme.working : Theme.faint)
                                .opacity(done(i) || i == step ? 1 : 0.4)
                                .frame(width: 6, height: 6)
                                .overlay(Circle()
                                    .stroke(Theme.waiting, lineWidth: i == step ? 1.5 : 0)
                                    .frame(width: 11, height: 11))
                                .padding(4)
                                .contentShape(Rectangle())
                                .onTapGesture { onStep(i) }
                                // A bare 6pt circle says nothing at all without this.
                                .accessibilityLabel("Question \(i + 1) of \(question.items.count)")
                                .accessibilityValue(done(i) ? "answered" : "not answered")
                                .accessibilityAddTraits(i == step ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction(.default) { onStep(i) }
                        }
                    }
                    Text("\(step + 1) of \(question.items.count)")
                        .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                    // Arrows belong to whatever is focused behind this panel, so the dots are
                    // the way across and saying so beats leaving it to be discovered.
                    Text("· click a dot to jump")
                        .font(Theme.mono(Type.micro)).foregroundColor(Theme.faint.opacity(0.75))
                }
            }
        }
        .padding(.horizontal, 16)
    }

    /// What the question means, in words that do not assume the codebase. Sits above the
    /// options and inside the same scroll, so it can be long without costing anyone a control.
    private var explainer: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "lightbulb")
                .font(.system(size: 10)).foregroundColor(Theme.amber)
                .frame(width: 15, height: 15)
            if let explanation {
                Text(Explain.split(explanation).lead)
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("reading the question…")
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .padding(.horizontal, 16)
        // A lightbulb glyph beside prose is not self-describing; name what the prose is.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(explanation == nil ? "Reading the question" : "What this question means")
        .accessibilityValue(explanation.map { Explain.split($0).lead } ?? "")
    }

    private var explainedOptions: [Int: String] {
        explanation.map { Explain.split($0).byIndex } ?? [:]
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The whole question, wrapped. Real ones reach 444 characters.
            Text(item.text)
                .font(Theme.name(Type.title)).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                // Says it is the ask, and how many ways there are out, before the options.
                .accessibilityLabel("Question. \(item.text)")
                .accessibilityHint(item.multi
                                   ? "Pick any number of the \(item.options.prefix(4).count) options below"
                                   : "Pick one of the \(item.options.prefix(4).count) options below")

            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(item.options.prefix(4).enumerated()), id: \.offset) { i, opt in
                    let on = chosen.contains(opt.label)
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(i + 1)")
                            .font(Theme.mono(Type.small))
                            .foregroundColor(on ? Theme.waiting : Theme.faint)
                            .frame(width: 15, height: 15)
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(on ? Theme.waiting.opacity(0.4) : Theme.hairline))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(opt.label)
                                .font(Theme.label(Type.title)).foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            // Every option in every real ask carries one of these.
                            if !opt.detail.isEmpty {
                                Text(opt.detail)
                                    .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }
                            // What picking THIS one means, under the option it is about — the
                            // explanation is useless three options away from what it describes.
                            if let why = explainedOptions[i + 1] {
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "lightbulb")
                                        .font(.system(size: 9)).foregroundColor(Theme.amber)
                                    Text(why)
                                        .font(Theme.mono(Type.small))
                                        .foregroundColor(Theme.amber.opacity(0.85))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.top, 1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(on ? Theme.waiting.opacity(0.10)
                              : hot == opt.label ? Theme.raised : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(on ? Theme.waiting.opacity(0.28) : Color.clear))
                    .contentShape(Rectangle())
                    .onHover { h in withAnimation(Motion.hover) { hot = h ? opt.label : nil } }
                    .onTapGesture { if !handedOver { onPick(opt.label) } }
                    // Chosen is carried by a wash and a hairline only, so .isSelected is the
                    // sole thing that tells a listener what is already picked.
                    .modifier(OptionVoice(
                        index: i, label: opt.label,
                        value: Self.optionValue(opt.detail, explainedOptions[i + 1]),
                        chosen: on, multi: item.multi, handedOver: handedOver,
                        onPick: { if !handedOver { onPick(opt.label) } }))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The option's reasoning and, when it was asked for, what picking it would mean. On screen
    /// the detail is clamped to three lines; spoken, there is no reason to clamp it.
    static func optionValue(_ detail: String, _ why: String?) -> String {
        [detail, why.map { "what this means, \($0)" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// Typing beats hunting for the option that almost fits, and Claude's own picker offers it,
    /// so its absence read as the notch losing an answer rather than never having taken one.
    /// How tall the free-text answer may grow. Island.questionSize reserves exactly this many
    /// lines, so the field can never outgrow the card and push its own submit button away.
    static let composeLines = 4

    private var other: some View {
        let on = !text.isEmpty
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: "pencil")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(on || typing ? Theme.waiting : Theme.faint)
                .frame(width: 15, height: 15)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(on ? Theme.waiting.opacity(0.4) : Theme.hairline))
            if typing {
                TextField("", text: Binding(get: { text }, set: onType), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.label(Type.title)).foregroundColor(Theme.text)
                    .lineLimit(1...Self.composeLines)
                    .focused($writing)
                    .onAppear { writing = true }
                    .onSubmit { isLast ? onSubmit() : onConfirm() }
                    // The field keeps its own element: grouping it away would take the text
                    // cursor with it, so only the resting state below is grouped.
                    .accessibilityLabel("Your own answer")
                    .accessibilityHint(isLast ? "Return submits" : "Return moves to the next question")
            } else {
                Text(on ? text : "or type your own answer")
                    .font(Theme.label(Type.title))
                    .foregroundColor(on ? Theme.text : Theme.faint)
                    .lineLimit(Self.composeLines).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(on ? Theme.waiting.opacity(0.10) : typing ? Theme.raised : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(on || typing ? Theme.waiting.opacity(0.28) : Theme.hairline.opacity(0.6)))
        .contentShape(Rectangle())
        .onTapGesture { onBeginType() }
        .modifier(ComposeVoice(typing: typing, typed: text, onBeginType: onBeginType))
    }

    private var preview: some View {
        // The column is reserved for the whole question so hovering cannot resize the card,
        // but an option with no preview shows empty space rather than a label over nothing.
        let text = focused?.preview ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            if !text.isEmpty {
                Text("PREVIEW")
                    .font(Theme.mono(Type.micro)).foregroundColor(Theme.agentTint).tracking(1.2)
                Text(text)
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.top, 2)
        .frame(width: 230, alignment: .leading)
        .overlay(alignment: .leading) {
            Rectangle().fill(text.isEmpty ? Color.clear : Theme.hairline).frame(width: 1)
        }
        // The column is always laid out, so an empty one must not become a stop that says nothing.
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(text.isEmpty)
        .accessibilityLabel("Preview of the focused option")
        .accessibilityValue(text)
    }

    /// Always visible, because a card with no button reads as a card with nothing to do — and
    /// on the last question the difference between "answered" and "submitted" is invisible
    /// unless something says so.
    private var footer: some View {
        let last = isLast
        return HStack(spacing: 10) {
            if handedOver {
                // The chat owns it now. The card stays so the question is readable in both
                // places, but it is a copy — the only thing left to do here is go there.
                Text("waiting for your answer in the chat")
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.waiting)
                    .accessibilityLabel("This card is now a copy. The chat is waiting for your answer")
                Spacer(minLength: 0)
                Text("go to the chat")
                    .font(Theme.mono(Type.small)).foregroundColor(Theme.text)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().stroke(Theme.hairline))
                    .contentShape(Capsule())
                    .onTapGesture(perform: onJump)
                    .accessibilityLabel("Go to the chat")
                    .accessibilityHint("The chat owns this question; answer it there")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, onJump)
            } else {
            Text(typing ? (isLast ? (allAnswered ? "⏎ to submit" : "⏎ for what is missing")
                                  : "⏎ for the next question")
                        : item.multi ? "\(chosen.count) selected · ⌘⌥1–4 toggles"
                                     : "⌘⌥1–4 to choose")
                .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                // "⏎" and "⌘⌥1–4" are glyphs a screen reader cannot sound out.
                .accessibilityLabel(typing
                    ? (isLast ? (allAnswered ? "Return to submit" : "Return shows what is missing")
                              : "Return for the next question")
                    : item.multi ? "\(chosen.count) selected. Command Option 1 through 4 toggles"
                                 : "Command Option 1 through 4 to choose")
            // The way OUT, not a way to answer — and it is one-way: the hook is released and
            // the card cannot take the answer back. As an outlined capsule it was the
            // brightest control on a card nobody had answered yet, because submit sits at
            // 0.55 until something is picked. So the button that gives the question away
            // looked like the button that answers it, and it was clicked that way. A quiet
            // link now, with the hit area on the words rather than a capsule around them.
            Text("answer in chat →")
                .font(Theme.mono(Type.small)).foregroundColor(Theme.faint)
                .contentShape(Rectangle())
                .onTapGesture(perform: onJump)
                // One-way and unrecoverable, so the hint says so before it is activated.
                .accessibilityLabel("Answer in chat instead")
                .accessibilityHint("Hands the question to the chat. This cannot be undone")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, onJump)
            Spacer(minLength: 0)
            if question.items.count > 1 {
                Text("\(doneCount) of \(question.items.count) answered")
                    .font(Theme.mono(Type.small))
                    .foregroundColor(doneCount == question.items.count ? Theme.working : Theme.faint)
            }
            if !last {
                button("next", filled: false, on: answered, action: onConfirm)
                    .accessibilityHint(answered ? "Moves to the next question"
                                       : "Answer this question first")
            }
            // Always present, never automatic: nothing is sent until this is pressed, and it
            // stays inert until every question in the ask has an answer.
            button("submit", filled: true, on: true, action: onSubmit)
                .opacity(allAnswered ? 1 : 0.55)
                // The 0.55 wash is the only sign it will not send yet, and opacity says
                // nothing out loud — so the value carries what is still missing.
                .accessibilityValue(allAnswered ? "ready"
                                    : "\(doneCount) of \(question.items.count) answered")
                .accessibilityHint(allAnswered ? "Sends your answers"
                                   : "Every question needs an answer before this sends")
            }
        }
        .padding(.horizontal, 16)
    }

    private func button(_ title: String, filled: Bool, on: Bool,
                        action: @escaping () -> Void) -> some View {
        Text(title)
            .font(Theme.label(Type.body))
            .foregroundColor(!on ? Theme.faint : filled ? Theme.bg : Theme.text)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Capsule().fill(on && filled ? Theme.waiting : Theme.raised))
            .overlay(Capsule().stroke(on && !filled ? Theme.hairline : Color.clear))
            .contentShape(Capsule())
            .onTapGesture { if on { action() } }
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { if on { action() } }
    }
}


/// A tiny dial for context pressure — shape carries the reading before the number does.
struct ContextRing: View {
    let pct: Int
    var size: CGFloat = 9

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 1.6)
            Circle()
                .trim(from: 0, to: min(1, Double(pct) / 100))
                .stroke(pct >= 90 ? Theme.failed : pct >= 75 ? Theme.amber : Theme.muted,
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}
