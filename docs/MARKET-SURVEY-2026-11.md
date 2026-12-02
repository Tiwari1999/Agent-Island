# Market facts gathered 2026-11-30 (verified via gh API)

## Category size & crowding
- topic:dynamic-island = 1,392 repos; 1,032 (74%) created since 2026-09-01
- topic:notch = 1,406 repos
- Of the 1,392: >1000 stars = 6 | >500 = 13 | >100 = 46 | >50 = 67 | >10 = 170
  => 1,222 repos (88%) under 10 stars. Agent Island is here (1 star).
- topic:dynamic-island + "claude" = 275 repos; + "agent" = 166

## Speed of leaders (created -> stars)
| repo | stars | created | pushed |
|---|---|---|---|
| getagentseal/codeburn | 11946 | 2026-04-13 | 2026-11-27 |
| Louis-CFM/coucou | 7521 | 2026-09-27 | 2026-11-30 |  <-- 7.5k in 9 weeks
| Ebullioscopic/Atoll | 5384 | 2024-11-01 | 2026-11-30 |
| wxtsky/CodeIsland | 2604 | 2026-04-06 | 2026-10-28 |
| farouqaldori/vibe-notch | 2533 | 2025-12-09 | 2026-04-20 (STALE) |
| Renly1994/xiaotang-daozai | 2177 | 2026-11-03 | 2026-11-30 | <-- 2.2k in 4 weeks
| erha19/ping-island | 1152 | 2026-04-03 | 2026-10-15 |
| jazzenchen/agent-hud-open | 1016 | 2026-10-22 | 2026-11-29 |
| Tiwari1999/Agent-Island | 1 | 2026-08-31 | 2026-11-17 |

Agent Island is OLDER than coucou (which has 7521 stars) and older than
xiaotang-daozai, agent-hud-open. Age is not the problem.

## Agent Island distribution reality
- 1 star, 1 fork, 0 watchers, MIT, homepage agentisland.in
- Topics present: ai-agents claude-code codex cursor developer-tools gemini-cli
  macos menubar notch opencode swift
- **MISSING topic: dynamic-island** (the 1,392-repo topic page = where the traffic is)
- Release downloads TOTAL across all releases: 17 (v0.5.14=6, v0.5.13=5, v0.5.12=6)
- 9 releases (v0.5.5-v0.5.11) shipped with ZERO assets

## VERIFIED PAIN POINTS in leaders' issue trackers (the wedge candidates)

### 1. SSH / remote sessions — biggest unmet demand
- CodeIsland: "SSH支持", "ssh 连接失败", "[Bug] v1.0.38 合盖唤醒后远程 SSH 未自动恢复"
- ping-island: "VS Code Remote SSH 连接时，Claude Code / Codex 插件无法触发 hook",
  "远程 SSH Codex CLI 会话不显示", "SSH 显示连接不稳定失败"
- Who claims SSH remote monitoring? ONLY 0-28 star repos:
  ShunmeiCho/cc-notch (0), Eskeeet/frieren-agent-monitor-pet (28),
  xbghc/claude-status (0), zhuwq585/CA_Dashboard (0)
- => Most-requested feature of the leaders, solved by nobody with traction.

### 2. Battery / CPU — structural, category-wide
- CodeIsland: "耗电奇高，求赶紧解决" (power draw extremely high, fix urgently);
  "[Regression] v1.0.39 freezes on startup with 100% CPU on macOS 15.6.1 (M1)";
  "[Performance] v1.0.31 sustains ~10% CPU while idle; render loop and polling remain active";
  "[Bug] Main thread hangs at 100% CPU in CompletionReplyView layout feedback loop"
- ping-island: "对电脑能耗消耗太高", "Performance: excessive memory, disk I/O, and energy consumption"
- coucou: "Windows and Linux: the open Coucou window no longer keeps a CPU core busy (#792)"
- => They POLL. A hook/event-driven architecture is a defensible technical claim.

### 3. Hook fragility
- CodeIsland: "hooks 报错", "claude-code CLI最新版plan mode 交互失败",
  "使用claude-mem插件触发codeisland勾子问题" (conflicts with other plugins),
  "2026/05/22 不支持新版Antigravity" (broke on agent update)
- ping-island: "codex 卡在 PermissionRequest hook 阶段阻塞，岛内无提示权限交互"
  (BLOCKS the agent when the hook fails — worse than not having the feature)

### 4. Terminal jump-back failures
- CodeIsland: "ghostty中打开的的会话，通过灵动岛点击无法跳转"
- ping-island: "mac os 点击终端跳转异常"
- Agent Island already detects 8 terminals incl. Ghostty — possible existing strength.

### 5. Sleep prevention during long runs
- ping-island: "Prevent idle sleep while sessions are working" / power assertion (shipped)

### 6. Island occludes content
- ping-island: "模型用量被刘海遮挡" (usage hidden behind notch),
  "UI Scaling Issues in More Space (1800×1169)"

### 7. Opt-out / trust
- ping-island: "能否提供选项完全关闭island接管提问与审批"
  (can you let me fully disable the island taking over questions & approvals)

## VERIFIED in Agent-Island source (my own reads, 2026-11-30)

### Terminals: 8, real env-var detection (CONFIRMED)
Env vars in *.swift: CMUX_SURFACE_ID, ITERM_SESSION_ID, KITTY_WINDOW_ID,
TERM_PROGRAM, TMUX_PANE, WARP_FOCUS_URL, WEZTERM_PANE
Name mentions: warp(101) iterm(33) kitty(24) wezterm(23) cmux(23) ghostty(22)
=> Ghostty IS supported. Note: Ghostty jump-back is an OPEN FILED BUG in CodeIsland
   ("ghostty中打开的的会话，通过灵动岛点击无法跳转"). Existing competitive strength.

### Architecture: already partly event-driven (CONFIRMED — do not overclaim)
- Sources/AgentIsland/HookStream.swift:143,207 uses DispatchSourceFileSystemObject
  (makeFileSystemObjectSource) => event-driven, NOT polling
- Sources/AgentIsland/SourceWatcher.swift also event-driven
- BUT Island.swift:580 repoll() still has a repeating Timer:
    collapsed = 0.75s interval, expanded = 0.06s
  Author's own comment: "16 wakeups a second for that is pure battery burn"
  => energy discipline is ALREADY a stated design value in this codebase.
- Approvals.swift:142 Timer 5s touch(); Approvals.swift:121 asyncAfter 0.25 poll
- GAP: zero thermal / low-power-mode awareness. grep for thermal|lowPower|
  beginActivity|NSBackgroundActivity|idleSystemSleep => NO MATCHES.
  So: no NSProcessInfo.thermalState, no isLowPowerModeEnabled, no power assertions.
  (ping-island already SHIPPED power assertions to prevent sleep mid-run.)

## Monetisation of leaders (all free, no funding links found)
- coucou: MIT, site louis-cfm.github.io/coucou/ , no FUNDING.yml
- CodeIsland: MIT, no homepage, no FUNDING.yml
- ping-island: Apache-2.0, erha19.github.io/ping-island/
- agent-hud-open: Apache-2.0, agenthud.app
=> Category has NO revenue model. Vision must be explicit whether this is a
   business or a reputation/portfolio asset.

## CORRECTIONS to my own earlier reads (verified 2026-11-30)

1. **SSH remote monitoring ALREADY SHIPS in Agent Island.**
   - Sources/AgentIsland/RemoteSource.swift (124 lines) + hooks/remote-probe.py (207)
   - Hosts: ~/.config/agentisland/remotes, one per line
   - AGENTLESS: "probed by a script sent on stdin so nothing is ever installed remotely"
   - ssh -o BatchMode=yes -o ConnectTimeout=8 <host> python3 -   (60s slow clock)
   - CLI: --probe-remote <host>
   => This is the leaders' #1 unmet request (CodeIsland "SSH支持", ping-island
      "VS Code Remote SSH ... 无法触发 hook"). It is ALREADY BUILT HERE.
      The wedge is therefore DISTRIBUTION/POSITIONING, not engineering.
      Not mentioned in the repo description or topics. Downloads: 17 total.

2. **Refresh spawns ZERO subprocesses and the suite DOES enforce it.**
   - tests/selftest.py:622 "=== 9g. zero spawns at idle ==="
   - tests/selftest.py:628 check("a refresh spawns zero subprocesses", ... "0 spawns")
   - Discovery is syscall-only: proc table, KERN_PROCARGS2 env blocks, cwd, tty;
     git via FileManager reads. FSEvents (SourceWatcher, 2.0s latency) triggers refresh.
     Cadence 15s active / 180s idle.
   => Supersedes my pre-compaction note that "no test asserts it". IT DOES.
      This makes the energy claim defensible vs rivals' documented 10% idle CPU /
      100% CPU hangs / "耗电奇高".

3. Vendor count is FIVE, not six: claude, codex, cursor, gemini, opencode
   (AgentSource.swift:6). My grep's 101 "amp" hits were substring false positives.
   vs CodeIsland 30+, coucou/agent-hud 25+.  <-- hard spec gap on the headline metric.

4. Approvals only for Claude + OpenCode (Capabilities.swift:
   Capability.approvals(v) == (v == .claude || v == .opencode)).
   Question cards: Claude Code only. Task progress: Claude Code only.

## Other high-value facts from inventory
- NO iPhone / Watch / Lock Screen / Live Activities / widgets / Shortcuts.
  Leaders coucou + CodeIsland + agent-hud ALL have phone companions. Biggest feature gap.
- NO plugin API (hard-coded AgentSource array, AgentStore.swift:427).
  xiaotang-daozai has a plugin MARKETPLACE; k4 has a documented plugin API.
- Has a real VS Code/Cursor extension (agentisland.ide-focus) for precise terminal focus.
- Cost tracking: hard-coded USD/Mtok table, labelled "API-equivalent — subscription
  usage isn't billed per token" (honest framing rivals often get wrong).
- Published artefacts other tools could read: /tmp/agentisland.rows.json manifest.
  => a latent integration surface / de-facto API.
- docs/rival-results.md: measured head-to-head on a shared-cwd bed:
  Agent Island 6/6 jumps landed; Open Island 0/6; CodeIsland 0/3 and saw only 1/6 sessions.
  CodeIsland silently appended its hook to 11 events in ~/.claude/settings.json on first
  launch without a prompt. => Agent Island's routing is MEASURABLY best-in-class.
- Accessibility debt: 23 onTapGesture, 0 Button => no keyboard nav / VoiceOver.
- Not notarized (cask path), bundle id carried off an employer domain.

## CLUSTER A (direct rivals) — decisive findings

### Freshness filter: half the "leaders" are abandoned
- vibe-notch 2533* — LAST PUSH 2026-04-20 (7 months stale), SINGLE agent (Claude Code only),
  ships Mixpanel analytics ON BY DEFAULT. Stars = first-mover brand equity, not a live product.
- agentnotch 221* — last push 2026-01-19 (10 months stale). OTel-based => CANNOT ever approve.
- CodeIsland 2604* — last push 2026-10-28 (~1 month stale).
- ACTUALLY MOVING: coucou, agent-hud-open, agentbro, codex-pacer, vibe-island.

### Table stakes (8-10 of 10 rivals have these) — shipping them buys NOTHING
notch status, approve/deny from notch, answer questions, jump-back, hook auto-install,
multi-session list, SSH remote (6/10).
=> Agent Island's SSH is NOT a differentiator after all. 6 of 10 rivals have it.
   CORRECTS my earlier wedge hypothesis. The leaders' SSH *bugs* are not absence.

### Agent counts (the headline spec)
CodeIsland 30+ | agent-hud 27 | vibe-island 25 | agentbro ~22 | ping-island 17+ |
coucou ~11+extensible | codex-pacer 5 | AgentIsland 5 | agentnotch 2 | MioIsland 2 | vibe-notch 1
CRITICAL CAVEAT: agent-hud publishes a per-agent CAPABILITY MATRIX — only 4 of its 27
do approvals+questions+replies+jump-back. Raw counts = detection coverage, NOT interaction.
=> Honest capability disclosure is a TRUST ASSET given everyone's inflated counts.
   Agent Island already HAS this internally (Capabilities.swift) but doesn't publish it.

### The two real moats being built
(a) OFF-DEVICE REACH — phone/Watch/Lock Screen. Only 4/10 have it. It is the ONLY thing
    anyone charges a subscription for.
    - coucou: iPhone, Lock Screen Allow/Deny, FACE ID per approval, own CloudKit (no vendor
      server), + community Android w/ fingerprint. No Watch.
    - CodeIsland: iPhone + WATCH + StandBy, free on App Store, LAN + BLUETOOTH dual transport,
      source in-repo. + ESP32 hardware desk buddy.
    - agent-hud: iPhone + Watch; SPEAK TO WATCH -> becomes a Codex session on the Mac.
    - MioIsland: "Code Light" iPhone, 147 countries, remote launch, QR pairing.
(b) QUOTA ECONOMICS
    - agent-hud: today/7/30/90d/1yr; per agent/model/session/TURN; sub-agent share, context
      fill, cache hits; list-price AND "what your plan would cost at API prices". Quota drives
      HUD glow colour (green/>=70% yellow/>=90% red). Publishes idle footprint: ~7% of a core,
      240MB RAM, 0.1Wh/8h.
    - codex-pacer: the ACTIONABLE one — not how much is left but HOW FAST YOU'RE BURNING IT.
      Pace tick for even burn, forecast to reset, BANKED RESETS, hourly spend, budgets,
      credit EXPIRY REMINDERS. Also the ONLY one with a PROGRESS % RING (how far the task got).

### GAPS NOBODY HAS FILLED (candidate wedges)
1. SESSION RESUME / REWIND — 0 of 10. Genuine market-wide hole.
2. Documented, versioned third-party PLUGIN SDK — nobody. (agentbro has pet/skill packs via
   npm `abpets`; agent-hud has an MCP server + agent-authored UI; coucou has a `coucou_agent`
   hook tag. None is a real SDK.)
3. Team / multi-developer views — agentbro roadmap only.
4. Cross-device settings sync — agentbro roadmap only.
5. Honest per-agent capability disclosure — only agent-hud + CodeIsland.
6. Accessibility — nobody mentions VoiceOver/keyboard nav at all (AgentIsland has this debt too).

### Pricing proofs that exist
- vibe-island: ONE-TIME purchase + free trial, closed source. (The only paid notch monitor.)
- agent-hud: FREEMIUM — app free, phone+Watch free ON LAN, "Remote" (off-network, approvals,
  voice-to-session, Live Activities) = PAID SUBSCRIPTION. Only recurring revenue in cluster.
- Everyone else free => caps what local-only features can charge.

### Structural lesson for any approval feature
Approvals need a hook that BLOCKS and accepts a reply. Per-vendor limits are real:
Antigravity's PreToolUse can refuse but not approve; Claude Desktop Cowork fires NO hooks
(must read session files); MiniMax allows a hook only 10 seconds; Codex hook must be trusted
once via /hooks or it silently no-ops; Hermes needs `y` per hook or hooks_auto_accept:true.
=> A blanket "supports N agents" claim is dishonest. Capability matrix required.

### Agent Island's MEASURED advantage (docs/rival-results.md, shared-cwd bed)
AgentIsland 6/6 jumps landed | Open Island 0/6 | CodeIsland 0/3, saw only 1/6 sessions.
vibe-island claims "precise jump-back to exact tab/split pane"; CodeIsland has an OPEN
Ghostty jump bug. => Routing precision is a real, measured, defensible edge. Nobody else
has published a head-to-head.

## CLUSTER B (general notch utilities) — key strategic findings

### CORRECTION: a real third-party plugin runtime DOES exist in the notch market
**shobhit99/SuperIsland (686*)** — the only true third-party runtime found:
- Extensions = JavaScript packages in a SANDBOXED JavaScriptCore context
- ExtensionHost/ (JS runtime, manager, bridge); drop a folder in Extensions/ => auto-discovered
- Layout: manifest.json (req), index.js (req), settings.json (opt schema), assets/icon.svg
- manifest `permissions`: storage (SuperIsland.store), network (http.fetch), media
  (system.getNowPlaying), notifications
- manifest `capabilities`: compact (pill ~188x34pt), expanded (drawer 360x80),
  fullExpanded (400x200), backgroundRefresh (drives onRefresh on refreshInterval), settings
- Injected global w/ DECLARATIVE VIEW DSL: island.setCompactView({left,center,right}),
  setExpandedView({rows:[{type:"text"|"icon"|"buttons"}]}) — JS never touches SwiftUI
- Lifecycle: onInit, onRefresh, onAction(action), onSettingsChanged(key,value)
- Docs at dynamicisland.app/docs
=> So "nobody has a plugin SDK" is WRONG for the general notch market.
   It is unclaimed ONLY in the AGENT-MONITOR niche. Important distinction.

### Two more extensibility models worth copying (script-based, lower effort than JS sandbox)
- **OnlySwitch (6088*) "Evolution"** — most PRACTICAL user-extensibility: custom switches
  from Shell or AppleScript. A Switch = 4 fields (Check status / True condition / Turn on /
  Turn off); Button = 1 script. Tested in-app before saving, hotkey-assignable, works in
  WidgetKit widgets, shared via a community **Evolution Gallery** (+ Shortcuts Gallery).
  Security explicitly called out: Evolutions run with OnlySwitch's permissions, review before import.
- **mew-notch** — "Customisable Bash Script View": run arbitrary bash, render output in the
  notch. Shell-output widgets, no plugin API.
- **cyclop / OpenYoink / ComfyNotch / NotchBar** — modular but FIRST-PARTY ONLY.
  NotchBar's "extension architecture" is compile-time: fork + recompile, no manifest,
  no permissions, no sandbox, no distribution path.
- ghnotch: "easily add your own widgets" is an OPEN ROADMAP ITEM, not shipped.

### mrkai77/DynamicNotchKit (486*) — the LIBRARY everyone can adopt (macOS 13+, MIT)
Not an app. `DynamicNotch<Expanded, CompactLeading, CompactTrailing>` over 3 SwiftUI views.
`DynamicNotchControllable`: expand(on:)/compact(on:)/hide() — all async, await animation end.
States .expanded/.compact/.hidden. Styles: .notch(topCornerRadius:bottomCornerRadius:),
.floating(cornerRadius:), **`.auto`** — floating style chosen automatically on Macs WITHOUT a
notch, so ONE integration covers every Mac. HoverBehavior OptionSet (.keepVisible,
.hapticFeedback, .increaseShadow). TransitionConfiguration incl. skipIntermediateHides.
DynamicNotchInfo w/ progress-ring Label init. Escape hatch: public windowController.
=> PROVEN PATTERN: `.auto` solves no-notch Macs. Agent Island is notch-only today.
=> Also: this is how you become infrastructure rather than an app.

### Atoll (5384*, GPL-3.0) already does LLM USAGE TRACKING in a general notch app
"LLM usage tracking (from robinebers/openusage) + automated model pricing via OpenRouter API"
=> The general-purpose islands are ENCROACHING on the agent-monitor niche.
   OnlySwitch too: "Codex Usage / Claude Usage tabs — plan, 5-hour and weekly usage, reset
   times, credits; reads existing local Codex/Claude Code sign-ins".
   THIS IS THE REAL STRATEGIC THREAT: a 5-6k-star general notch app adds agent quota as ONE
   TAB among 41 switches, and the single-purpose agent monitor loses its reason to exist.

### Other notes
- notchprompt 1405* stale ~8mo; NotchBar 128* stale ~1yr (2025-12-12).
- textream (4446*) has a documented **Director Mode WebSocket protocol** (auth/setText/
  updateText/stop + state frames) — third parties can write director clients. Another
  "protocol not SDK" model.
- No-notch support: DynamicNotchKit `.auto`, OpenYoink (floating capsule), mew-notch
  (Island/HUD modes), cyclop. Atoll REQUIRES a notched MacBook.
- Several ship unsigned/unnotarised with documented `xattr -cr` (notchprompt, mew-notch,
  OpenYoink ad-hoc). => Agent Island's lack of notarisation is NORMAL here, not disqualifying.

## *** THE ABSORPTION THREAT (decisive for strategy) ***
Verified from OnlySwitch's own README (6,088 stars, pushed 2026-11-28):
- "**Claude Usage** shows the Claude Code account's plan and its reported five-hour, weekly,
  **model-specific**, and extra usage. It reads your existing Claude Code sign-in."
- "**Codex Usage** ... plan, remaining five-hour and weekly usage, reset times, available
  credits, and reset-credit information. Uses the existing local Codex sign-in."
- Both are OPTIONAL TABS toggled in Settings -> Tabs (i.e. ~2 of ~41+ features).
- **OnlyRemote** = iPhone/iPad App Store companion over local network, pair a device,
  choose which tabs appear — INCLUDING Codex Usage and Claude Usage.
- **OnlyRemote Plus = PAID TIER** (unlocks Sound Mixer, Brightness, Screenshots tabs).
- Credits CodexBar as inspiration; uses CodexKit + ollama-swift.
- Also has "Only Agent" (macOS 26+) + OpenClaw integration via deeplinks/skills.

Atoll (5,384*) likewise ships "LLM usage tracking (from robinebers/openusage) + automated
model pricing via OpenRouter API".

=> CONCLUSION: the quota/usage dimension is ALREADY ABSORBED by general-purpose notch and
   menu-bar apps that have (a) far more stars, (b) a shipping iPhone companion, (c) an
   actual paid tier, and (d) 40+ other reasons to stay installed.
   Agent Island MUST NOT position on quota display. It cannot win there.
   This is exactly the user's own idea-validation rule: "kill anything an incumbent can
   absorb in one sprint." Quota display = absorbed already.

=> What CANNOT be absorbed as "one more tab":
   - Approval as a SECURITY boundary (breadth probe, NEVER_AUTO, ownership checks) — this
     is a correctness/safety system, not a readout. A 41-switch utility will not build it.
   - Precise routing to the exact pane across 8 terminals (measured 6/6 vs rivals 0/6).
     Requires per-terminal handle plumbing; it is deep, unglamorous, per-host work.
   - Zero-spawn/低-energy discovery enforced by tests (rivals documented at 10% idle CPU).
   - Honest per-agent capability disclosure.
   These are all ENGINEERING-DEPTH moats, not feature-count moats.

## *** CLUSTERS C/D/E: FINDINGS THAT KILLED MY FIRST DRAFT'S CLAIMS ***

### 1. The "trust/audit" position is ALREADY BUILT by rawsun007/claude-notch (116*)
Created 2026-05-17, pushed 2026-11-27, Swift, NOASSERTION licence. VERIFIED FIRSTHAND
from its README + file listing (BiometricAuth.swift exists):
- **Touch ID / Face ID confirm on destructive commands** (rm -rf, sudo, force-push => red
  card); press-and-hold fallback when Touch ID off; Claude Code's 2-min countdown for
  recursive rm; opt-out in Settings -> Privacy
- **VoiceOver support, done properly**: "The notch never steals focus, so a card could sit
  there silently. When one appears it is announced instead: the ask, the diff read as
  'removing 1 line, adding 2', and the keys that answer it." Queue announces Return-allows-all.
  "a destructive command never claims a key that does nothing."
- **Rules inspector**: smart always-allow (whole tool vs one exact command), persistent,
  readable/deletable list, EXPORT to settings.json
- **"Check what Claude actually did"** (opt-in): compares closing message vs the actual turn,
  flags claimed changes that never happened or "tests pass" when none ran
- **Deny with a reason** (note field so Claude adapts: "use ripgrep, not grep")
- Red/green inline diff in the card; MCP sign-in cards; spending caps + alerts (80%/100%,
  per-session + per-day); budget FORECASTING incl. when the plan limit arrives from burn rate
- Skills cost accounting (per-skill token cost, run frequency, On/Name-only/Only-when-typed/Off)
- SIGNED + NOTARIZED + STAPLED, universal, Homebrew cask, spctl verification in README
- Floating pill on non-notched displays; renders on EVERY screen simultaneously
- 10 languages; VoiceOver; Reduce Motion respected; MIGRATING.md from Vibe Notch/Claude Island
=> AgentIsland is BEHIND this 116-star repo on: Touch ID, VoiceOver, notarisation,
   non-notch support, i18n, rules inspection/export, spend caps, destructive-command UX.
   The "audited one" position is NOT open. It is occupied and better executed.

### 2. "Background sessions" gap is ALSO taken — asafofer/perch (41*, Swift, MIT)
- Explicitly a notch app: "See when Claude Code, Codex, OpenCode, pi or Cursor finish or
  need you, answer them from your Mac's notch, and jump back to the exact session."
- **"Where was I"**: after a break (default 20 min idle) a card drops with the session, what
  the agent did, and the next step if stated. Never appears on its own before that.
- Jump to exact tab (Terminal, iTerm2, Ghostty, Warp) + herdr/tmux pane, cmux split, agterm
  pane; an ENDED session reopens where it last ran; Conductor workspaces; Cursor chats (beta)
- Full keyboard: cmd-opt open, ctrl-opt-P where-was-I, ctrl-opt-L all sessions, A/D allow/deny,
  1-4 answer, R reply, N not-now (30min/2h/tomorrow)
- Architecture: AppKit shell + PerchCore (pure, tested) emitting a JSON snapshot drawn by a
  web view. Reads ~/.claude/projects, ~/.codex/sessions, OpenCode db, ~/.pi/agent/sessions,
  ~/.cursor/projects. Hooks OPTIONAL: "Without hooks it reads transcripts and can only guess
  when an agent is waiting for you." Non-notch displays get a top-centre tab.
=> My draft's "19 unwatched background sessions is wholly unclaimed" is WRONG.

### 3. Spend ENFORCEMENT (not display) is taken by codeburn (11,946*)
- `codeburn guard install` installs Claude Code HOOKS that **warn a session past $5 and STOP
  it at $15**, plus loop/retry detection. guard status / guard uninstall.
- `codeburn optimize`: scans sessions+config for token waste (file re-read every turn, unused
  MCP server, a CLAUDE.md long enough to ride in every request), grades findings, states
  projected saving, `--apply` with backups + `codeburn act undo --last`; `act report` checks
  promised vs actual.
- 4 surfaces on one local dataset: TUI (npx codeburn), desktop app (mac/Win/Linux GNOME ext),
  menu-bar popover, `codeburn web` dashboard. **Capacity Dock** = thin rail on any screen edge,
  one ring per provider = the closest thing to a notch/overlay.
- Spend by tool/model/project/GIT BRANCH/task; compare two periods w/ delta; **PR "Yield"**
  page matching spend to PRs that shipped.
- Product Hunt featured; Anthropic "Codex and Claude for Open Source" badge; Discord; npm.

### 4. The notch is not even an uncrowded corner
Cluster E's own headline: 2 of 22 menu-bar tools ARE notch apps (perch 41*, Lunavect 47*).
"the notch is a small, low-star corner of a very crowded menu-bar category whose leader has
11,946 stars."

### 5. Cross-platform correction
basionwang-bot/HermesPet is NOT non-Mac — native macOS 14+ Swift/SwiftUI notch app; its
GitHub `language: TypeScript` is wrong (landing repo for a signed DMG).
xiaotang-daozai (2,177*) = Rust/egui, Windows 10/11 x64 ONLY, Chinese-only README; dock to
any edge, OLED pixel-shift, auto-yield to foreground windows; WeChat/QQ/WeCom/Feishu/DingTalk
unread via TASKBAR FLASHING (explicitly not reading chat content).

## Plugin systems: MATURE and MULTIPLE (direction D is fully dead)
- **xiaotang-daozai** has a real plugin MARKETPLACE w/ a separate submissions repo
  (Renly1994/xiaotang-daozai-plugins). Manifest `plugin.json` with id/name/author/version/
  **api:1** (versioned!), runtime:"js", refreshSeconds, entry, cover, owner, capabilities
  ["settings","card","storage","timer"], dataVersion, permissions, typed `settings` schema
  (text/date/...). Entry exports a PULL-MODEL `refresh({settings, today}) -> {card, storage}`
  rather than an event loop. Review + marketplace publishing pipeline.
- **Fuyu (552*)** plugin platform is even further: TS/JS, backend logic in a Node process the
  island SPAWNS, UI is React mounted into RESERVED SLOTS; manifest is just package.json;
  distributable is a single `.fuyu` file; `npm create fuyu-plugin@latest`, `npm run dev`
  hot-installs into the running island. Marketplace in-app + website; you submit a COMMIT
  HASH, **the market builds from source, reviews every version, and applies a cooling-off
  period**. AND the plugin platform itself is open-sourced separately as TixXin/tauri-cordis
  (MIT) so ANY Tauri app can adopt it. Kernel = Cordis.
  Also: cross-device sync with END-TO-END ENCRYPTION over a shared folder or WebDAV; theme market.
- **SuperIsland** (cluster B): sandboxed JavaScriptCore, manifest+permissions+capabilities+view DSL.
- **crest (232*)**: "your own tools in HTML, CSS and JavaScript, sandboxed"; also in the
  MICROSOFT STORE, signed by MS.
=> Four independent, more mature plugin platforms. A 1-star Swift app will not win here.

## Other notable rare ideas (for the backlog, not the vision)
- **MF-DEEV/OpenBar**: every session started from the island gets its OWN GIT WORKTREE (rare).
  Cross-platform mac/Win11/Linux; documented terminal-host support matrix.
- **claude-notch**: skills cost accounting (per-skill token cost + run frequency + On/
  Name-only/Only-when-typed/Off); drag a project folder onto the notch to start a session.
- **codeburn**: PR "Yield" page (which spend actually shipped); compare two periods w/ delta;
  spend by GIT BRANCH; `optimize` finds token waste (CLAUDE.md riding in every request).
- **claude-stats**: honest UI — shows Gemini/Kimi/MiniMax but says parsers NOT BUILT YET.
- **Buddi**: exists because Anthropic removed /buddy from Claude Code in v2.1.97.

## ================ BOTTOM LINE FOR THE VISION ================
Every position I considered is occupied, usually by someone better resourced:
- breadth ............ CodeIsland 30+, agent-hud 27, vibe-island 25
- phone/Watch ........ coucou, CodeIsland, agent-hud, MioIsland (+ OnlySwitch's OnlyRemote)
- quota display ...... ABSORBED by OnlySwitch 6088* and Atoll 5384* as one tab
- cost analytics ..... codeburn 11946* (4 surfaces, PR yield, branch-level, optimize, guard)
- spend enforcement .. codeburn `guard install` (warn $5 / STOP $15)
- trust/Touch ID/a11y  claude-notch 116* (notarized, VoiceOver, rules inspector, biometrics)
- background sessions  perch 41* ("Where was I", 20-min idle card)
- plugin platform .... xiaotang-daozai, Fuyu(+tauri-cordis), SuperIsland, crest
- session resume ..... still 0/10 in cluster A, but perch reopens ENDED sessions where they ran
- precise routing .... perch (exact tab + herdr/tmux/cmux/agterm panes), vibe-island (20
                       terminals incl. split panes), MioIsland (11 terminals)

What is left that is genuinely Agent Island's alone and NOT easily copied:
1. **Zero-spawn, test-enforced discovery** (selftest.py:622-628). NOBODY else claims this.
   Rivals have OPEN bugs for 100% CPU and ~10% idle; agent-hud markets 7%-of-a-core as good.
2. **A published, reproducible head-to-head on routing** (docs/rival-results.md, 6/6 vs 0/6
   and 0/3) WITH fairness caveats against itself. Nobody else publishes measurements.
3. **Auto-approval breadth probe** — refusing a rule that matches everything. Unique.
   (claude-notch has Touch ID on destructive commands, which is a different mechanism:
   it gates the ACTION; the breadth probe gates the RULE. Complementary, not duplicated.)
4. **Zero network at all.** Many rivals are local-first; AgentIsland is local-ONLY
   (only Sparkle + user's own ssh). vibe-notch ships Mixpanel ON by default.
=> The vision must be built on ENGINEERING MEASUREMENT, which is the only asset here that
   is both real and unoccupied. And it must be honest that this is a craft/reputation asset.
