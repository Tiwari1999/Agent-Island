# Agent Island — Feature Integration Plan

Companion to `docs/PRODUCT-VISION.md` and the ranked list in the Obsidian vault
(`Tech page/Agent Island product vision.md`). Survey data: `docs/MARKET-SURVEY-2026-11.md`.

**Strategic decision: go broad.** Match the feature surface of the leaders rather than hold a
niche. The survey supports it — the winners (coucou 7.5k★, OnlySwitch 6.1k★, Atoll 5.4k★) are
all maximalist, while the focused ones stalled (vibe-notch 2.5k★, single-agent, 7 months stale).

## The three invariants

Every feature below must hold these, because they are the only things no rival has:

1. **Zero subprocesses in the refresh path.** Enforced by `tests/selftest.py:622-628`
   ("a refresh spawns zero subprocesses"). Discovery is syscall-only (`KERN_PROCARGS2`,
   proc table, tty) plus FSEvents. A new feature that shells out on refresh breaks the one
   claim no rival can match. Put work behind an explicit user action or a slow clock.
2. **No network.** Only Sparkle's appcast and the user's own ssh. An iPhone companion must be
   local-network or peer-to-peer, never a vendor server.
3. **Opt-in, off by default.** This is how breadth coexists with an attention tool.
   Precedent: OnlySwitch's Settings → Tabs, OpenYoink's max-5-pinned-modules.

Keep the honesty invariant too: a capability an agent does not expose stays labelled on the
row (`README.md:233`) rather than implied.

---

## 1. Agent coverage: 5 → 20+

**Today:** `AgentSource.swift:6` — `enum Vendor { claude, codex, cursor, gemini, opencode }`.
Source list is a hard-coded array at `AgentStore.swift:427`.
**Rivals:** CodeIsland 30+, agent-hud 27, vibe-island 25, agentbro ~22, ping-island 17+.

**Work:** each vendor is one `AgentSource` conformance (`vendor`, `isAvailable`, `discover()`).
The event-name and tool-name canonicalisation that makes multi-vendor hooks tractable already
exists at `HookStream.swift:504-572`.

Priority order, by how often rivals name them: **Antigravity, GitHub Copilot CLI, Grok CLI,
Qwen Code, Kimi, Hermes, Factory Droid, Cline, Pi / Oh-My-Pi, OpenClaw, CodeBuddy, Qoder,
Trae, DeepSeek Harness, Amp, Aider, Kiro, ZCode**.

**Honesty requirement:** publish a capability matrix as you go (agent × approvals / questions /
jump / quota / write-back). Only agent-hud and CodeIsland do this; everyone else inflates.
Shipping 20 agents where 6 support approvals is fine *if you say so* — and it turns the spec
gap into a trust win rather than a lie.

**Known per-vendor limits to encode, not discover the hard way:** Antigravity's `PreToolUse`
can refuse but not approve; Claude Desktop Cowork fires no hooks at all (read session files);
MiniMax allows a hook only 10 s; Codex hooks must be trusted once via `/hooks` or they silently
no-op; Hermes needs `y` per hook or `hooks_auto_accept: true`.

## 2. iPhone companion with Lock-Screen approvals

**Rivals:** coucou (Lock-Screen Allow/Deny behind Face ID, syncs via the user's own CloudKit),
CodeIsland (iPhone **and Watch**, free, no account, Local Network + **Bluetooth** fallback so the
Live Activity and Watch stay fresh in background; companion source in-repo), agent-hud (paid
subscription for off-network; dictate to the Watch → a Codex session), MioIsland (147 countries).

**Architecture decision — do it CodeIsland's way:** local network + Bluetooth, no account, no
vendor server. coucou's CloudKit route also avoids a vendor server but adds an iCloud dependency.
agent-hud's paid off-network tier is the one model that *breaks* invariant 2.

**Note:** `Package.swift` declares a single macOS executable target. This is the largest item on
the list — a new target, pairing, a transport, and a Live Activity. Sequence it after 3–6, which
are days rather than weeks.

**Decide first:** pricing (see §Open question). The transport choice is downstream of it.

## 3. Inline diff on the approval card

**Confirmed absent** — no diff rendering in `Views.swift` or `ApprovalContext.swift`.
**Rivals:** 6 of 21 long-tail repos (claude-notch, agent-isle, OpenBar, NotchUser,
dynamic_ledge, openagentisland). claude-notch renders red/green inline.

The data is already on hand: `Approval.fullInput` carries the complete untruncated ask
(`HookStream.swift`), and `ApprovalContext.swift` already assembles the tool trail and lexical
risk flags. This is a rendering job on existing state, which is why it ranks above cheaper-sounding
items. Approving an `Edit` you cannot see is the weakest point in the current flow.

## 4. Touch ID on destructive commands

**Rival:** claude-notch ships `BiometricAuth.swift` — red card for `rm -rf`, `sudo`, force-push;
Touch ID or press-and-hold when Touch ID is off; opt-out in Settings → Privacy.
**Today:** zero `LocalAuthentication` usage. But `NEVER_AUTO` (`hooks/agentisland-rules.py:32`)
and `ApprovalContext`'s risk flags (rm -rf, sudo, git push, drop table, terraform destroy,
mkfs, fork bomb) already **classify** these commands — the gate is the missing half.

Pairs with the breadth probe rather than duplicating it: the probe refuses a dangerous *rule*,
Touch ID gates a dangerous *action*. Together that's a story nobody else has.

## 5. Deny with a reason

**Confirmed absent.** **Rival:** claude-notch ("use ripgrep, not grep").
A note field on the deny path so the agent adapts instead of stopping dead. The queued-input
machinery already exists (`TerminalWrite.queue` → `hooks/agentisland-input.py` answering the
`Stop` hook with `{"decision":"block"}`). Cheapest high-value item here.

## 6. Keyboard navigation + VoiceOver

**Today:** 26 `onTapGesture`, **0 `Button`** across `Sources/`. No keyboard path, no VoiceOver,
no `reduceMotion` on most surfaces (`Theme.swift:77` honours it only on bar chips).
Global hotkeys exist (`Hotkeys.swift`, Carbon, 14 bindings) but only for the approval verbs.
`docs/HANDOFF.md` already lists this as a known debt, including `Theme.faint` at 3.12:1 contrast
and a console stamp at 1.99:1.

**Rival:** claude-notch's implementation is the bar — "The notch never steals focus, so a card
could sit there silently. When one appears it is announced instead: the ask, the diff read as
'removing 1 line, adding 2', and the keys that answer it." A queue announces Return-allows-all,
and a destructive command never claims a key that does nothing.

An app whose purpose is granting authority must be operable without a mouse. Converting
`onTapGesture` → `Button` also gets press states and focus rings for free.

## 7. Spend caps that stop a run

**Today:** `Costs.swift` computes spend (per day → model → tokens → USD, hard-coded price table)
and the panel shows today + month. No cap, no alert, no enforcement.
**Rivals:** codeburn (11,946★) `guard install` — hooks that **warn past $5 and stop the session
at $15**, plus loop/retry detection. claude-notch — per-session and per-day budgets, colour
warming orange→red, cards at 80% and 100%, and forecasts for *when the plan limit arrives* from
actual burn rate. Agent Island already computes `burnPerHour` and `exhaustsIn` (`Status.swift`),
so the forecast is nearly free.

Enforcement belongs in the hook (like codeburn's), not the UI, so it works when the island is closed.

## 8. Reply / compose into any session

**Today:** three delivery paths (`TerminalWrite.swift`) — `typed` (tmux, iTerm, kitty, wezterm,
cmux), `queued` (Claude only), `pasted` (Warp only, gated on Accessibility + Warp frontmost).
`HANDOFF.md` records the gaps honestly: **Warp has no write path at all** (TIOCSTI is refused by
macOS and no `warp://` action puts text in an existing pane; tmux is the workaround), and
Terminal.app, Ghostty and IDE terminals return `canWrite == false`.

**Rivals:** claude-notch (composer per session, ⌥⌘N global quick composer, **replies to
background agents via Claude Code's resume**), Buddi (full chat with markdown), OpenBar, NotchUser.

The background-agent reply path matters most here: 19 of 23 live sessions on this machine are
`host: "background"` with no terminal to type into, so `--resume` is the only route to them.

## 9. Render on all screens + pinning

**Today:** `Island.swift:177` — `activeScreen` is the screen under the cursor; `screen` is
`pinned ?? activeScreen`, so pinning exists but only one island is drawn at a time.
**Rivals:** 11 of 21 long-tail repos do multi-display; claude-notch renders on **every screen
simultaneously** with hover-expand following the cursor across displays; codex-pacer remembers a
per-display position.

Panel creation is already centralised (one NSPanel at max footprint, created once), so this is a
multiplexing change rather than a rewrite.

## 10. Notarization + localisation

**Notarization:** the cask path ships quarantined and unnotarized today (`spctl --assess` →
rejected, `Signature=adhoc`), so first launch needs right-click → Open. Only **3 of 21** long-tail
repos are notarized — claude-notch is signed + notarized + **stapled** with `spctl` verification
instructions in its README. `scripts/notarize.sh` already exists. This also unblocks Homebrew's
bare cask name, which additionally needs 225 stars.

**Localisation:** zero `NSLocalizedString` today. claude-notch ships **10 languages** with live
switching; CodeIsland 7; ping-island, Fuyu, crest all multilingual. A large share of this market's
activity is Chinese-language (xiaotang-daozai 2,177★ is Chinese-only; CodeIsland and ping-island's
issue trackers are substantially Chinese). zh-Hans first.

---

## Sequencing

**Wave 1 — days each, high visible value, no architecture change.**
#5 deny-with-reason → #3 inline diff → #4 Touch ID → #6 keyboard + VoiceOver → #7 spend caps.
Rationale: these finish the approval card, which is the product's core screen, and #6 is a
credibility fix that #4 depends on (a biometric gate reachable only by mouse is worse than none).

**Wave 2 — weeks, mechanical breadth.**
#1 agents 5 → 20+, with the capability matrix published as it grows. #10 notarize + zh-Hans.
#9 all-screens.

**Wave 3 — the big one.**
#2 iPhone + Lock Screen, after pricing is settled. #8's background-agent reply path can land
alongside it, since both are about reaching sessions you are not sitting in front of.

**Guardrail:** re-run `python3 tests/selftest.py` once at the end of each item and confirm
"a refresh spawns zero subprocesses" still passes. That check is the thing protecting the only
uncontested claim in this repo.

## Open question — pricing (blocks #2)

Every significant rival is free and permissively licensed with no funding link. Only two pricing
proofs exist: vibe-island's **one-time purchase + free trial** (closed source) and agent-hud's
**subscription for off-network access** — and off-network is exactly what invariant 2 refuses.

If #2 ships local-network-only, there is nothing to charge for. That is coherent if this is a
reputation asset rather than a business, but it should be a decision rather than a default,
because it determines #2's transport and target layout.
