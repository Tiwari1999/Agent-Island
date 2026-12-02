# Agent Island — Product Vision

*Drafted 2026-11-30 from a survey of ~85 notch / island / agent-monitor repos. Every market
and code claim below was verified; sources are named inline so you can re-check any of them.*

---

## 1. The honest starting position

| | |
|---|---|
| Repos on GitHub's `dynamic-island` topic | **1,392** |
| Created since 1 Sep 2026 | **1,032 (74%)** |
| Above 1,000 stars | **6** |
| Below 10 stars | **~1,222 (88%)** |

Agent Island is in the 88%: 1 star, 0 watchers, **17 total release downloads**.

Age is not the excuse. Agent Island was created 31 Aug 2026. `Louis-CFM/coucou` was created
**27 Sep 2026** — four weeks *younger* — and has **7,521 stars**.
`Renly1994/xiaotang-daozai` is four weeks old with 2,177.

**The category was discovered by a thousand people at once, and the winners won on
distribution speed and breadth.** A vision that assumes this project can win that race would
be a lie, and the first duty of a vision is to not be one.

## 2. Every obvious position is already taken

This is the uncomfortable core of the analysis, so it goes first.

| Position | Who already owns it |
|---|---|
| Agent breadth | CodeIsland **30+**, agent-hud **27**, vibe-island **25**, agentbro ~22. Agent Island: **5** (`AgentSource.swift:6`) |
| Phone / Watch / Lock Screen | coucou (iPhone, Lock-Screen Allow/Deny behind **Face ID**, own CloudKit, + community Android), CodeIsland (iPhone **and Watch**, free, Bluetooth fallback, + ESP32 hardware), agent-hud (iPhone + Watch, dictate to the Watch → a Codex session), MioIsland (147 countries) |
| Quota display | **Absorbed.** `OnlySwitch` (6,088★) ships a Claude Usage tab — "five-hour, weekly, **model-specific**, and extra usage" — a Codex tab, an iPhone companion (OnlyRemote) and a **paid tier**. `Atoll` (5,384★) ships LLM usage tracking with OpenRouter pricing. |
| Cost analytics | `codeburn` (**11,946★**): four surfaces on one dataset, spend by model / project / **git branch** / task, period comparison, a **PR "Yield"** page matching spend to shipped PRs |
| Spend *enforcement* | `codeburn guard install` — hooks that warn past **$5** and **stop the session at $15** |
| Trust, biometrics, accessibility | `rawsun007/claude-notch` (116★): **Touch ID/Face ID on destructive commands** (`BiometricAuth.swift`), a rules inspector with export, proper **VoiceOver** (diffs read as "removing 1 line, adding 2"), signed + notarized + stapled, non-notch pill, 10 languages |
| Unwatched background sessions | `asafofer/perch` (41★): **"Where was I"** — after 20 min idle, a card with the session, what the agent did, and the next step |
| Plugin platform | Four, all more mature: **xiaotang-daozai** (marketplace, `plugin.json`, versioned `api:1`), **Fuyu** (TS/JS, Node sidecar, React slots, `.fuyu` bundles, market builds from source with a cooling-off period — platform open-sourced as `tauri-cordis`), **SuperIsland** (sandboxed JavaScriptCore, permissions + view DSL), **crest** (sandboxed HTML/JS, in the Microsoft Store) |

Two of these were positions I had provisionally argued for and had to abandon on evidence.
A 116-star repo and a 41-star repo had already built them, better.

**Nothing on that list is winnable here.** Not "hard" — *not winnable*, by one person, against
teams with App Store presence, Product Hunt features and an Anthropic OSS badge.

## 3. The problem worth solving

From `/tmp/agentisland.rows.json` on this machine, right now:

> **23 live Claude Code sessions. 3 working. 19 of 23 are `host: "background"`.**

Nineteen sessions nobody is watching, with no terminal tab to jump to.

The constraint stopped being *information* — ten rivals solved the readout. It is now
**authority**: how a tired human keeps real control over work they cannot read. And the
market's answer is to add surface. coucou now does mail, music, crypto, a mascot wardrobe,
dictation and 28 sounds in a notch. Each addition spends the attention it claims to save.

The fear worth naming is not "I can't see my agents." It is:

> **"I approved something I didn't understand, because I was tired and there were nineteen others."**

`claude-notch` is the only rival that has taken this seriously, and it did so by gating the
*action* with a fingerprint. There is a second, complementary half nobody has built: gating
the *rule*.

## 4. Vision options considered

**A — The audited one.** No network, approval as a security boundary, measured not claimed.
*Verdict:* strongest remaining, but it must be scoped around `claude-notch`, not against it.

**B — The quiet one.** The notch that costs you nothing.
*Verdict:* the most genuinely unoccupied claim, but thrift alone doesn't move users. Best as
*evidence* for A, not the headline.

**C — The precise one.** Never lose a session: routing plus the resume hole (0 of 10 in the
direct cluster).
*Verdict:* weakened — `perch` routes to herdr/tmux/cmux/agterm panes and reopens *ended*
sessions; 19 of 23 live sessions have no tab to route to anyway.

**D — The substrate / plugin host.** *Rejected.* Four more mature platforms exist.

**E — The breadth race.** *Rejected.* coucou shipped iPhone + Lock Screen + Face ID + Android
+ Windows + Linux in nine weeks.

## 5. The vision

> ### The agent surface that proves its claims.
> **Every agent you run, under your authority — on a Mac you can still trust.**

Agent Island never touches the network. It treats "Allow" as a security decision rather than
a button — and uniquely, it refuses a permission *rule* that would quietly allow everything.
It states what it cannot do instead of inflating what it can. And it does this without
costing a watt you'd notice, because an attention tool that drains your battery has
misunderstood its job.

### Why this one, specifically

Because it is the only claim left that is **both true here and unoccupied**, and it is
already built:

| Claim | Evidence | Who else has it |
|---|---|---|
| **A refresh spawns zero subprocesses — enforced by the test suite** | `tests/selftest.py:622-628`; syscall-only discovery (`KERN_PROCARGS2`), FSEvents-driven; 2.4 MB DMG; one dependency | **Nobody.** Rivals carry open bugs for *100% CPU hangs*, *~10% idle CPU*, *"耗电奇高"*, *"excessive memory, disk I/O, and energy consumption"*. agent-hud markets **7% of a core** as a feature. |
| **A published, reproducible head-to-head** | `docs/rival-results.md`: 6/6 jumps landed vs Open Island 0/6, CodeIsland 0/3 — **with the fairness caveats recorded against itself** | Nobody publishes measurements at all |
| **The breadth probe** — an auto-approve rule that matches everything is *refused* | `hooks/agentisland-rules.py:46-68`, `NEVER_AUTO` at `:32` | Nobody. `claude-notch` gates the *action* with Touch ID; this gates the *rule*. Complementary. |
| **Zero network** | No server, no telemetry, no API key; only Sparkle's appcast and the user's own ssh | Most rivals are local-*first*; this is local-*only*. `vibe-notch` (2,533★) ships **Mixpanel on by default** |
| **Hardened by default** | Rules file ignored if symlink, not owned, or group/world-writable (`:74-83`); decisions dir 0700 with ownership verified (`TmpDir.swift:10-14`); atomic `rename(2)`; files 0600 | Not claimed elsewhere |
| **Honest capability reporting** | "A capability an agent does not expose is labelled on the row" (`README.md:233`); cost labelled *"API-equivalent — subscription usage isn't billed per token"* | Only agent-hud and CodeIsland publish capability matrices |
| **Tests that police their own documentation** | 1,021 `check()` calls; the suite verifies the README's own count hasn't drifted (`tests/selftest.py:5052-5057`) | Not seen anywhere |

This is the one position that **gets more valuable as the category gets more crowded.** With
1,032 three-month-old repos competing on feature counts — one of the most-starred shipping
default-on analytics, another having silently written itself into eleven hook events in
`~/.claude/settings.json` on first launch — *provable* beats *plausible*. Breadth claims decay.
Measurements compound.

And it cannot be absorbed the way quota display was. A 41-switch utility will add a usage tab;
it will not build a breadth probe, publish a reproducible rival benchmark, or make its test
suite audit its own README.

### Alignment with how this project already behaves

This is a description, not a redirection. `CLAUDE.md` already says *"Verify against the real
flow end to end. A green text-match proves nothing on its own — mutation-test a new assertion
by breaking the code and watching it fail,"* and *"Never drive the GUI with synthetic
clicks... It steals the user's machine."* The rival write-up lists what was **not** tested.

The vision is: **stop treating that as private hygiene and make it the product.**

## 6. What follows

**First — convert existing depth into visible proof.** These are near-free and already true.
1. **Publish the energy numbers.** A zero-spawn, test-enforced refresh beats agent-hud's
   advertised 7%-of-a-core while rivals carry open battery bugs. Measure idle CPU, RAM and
   Wh/8h; put them in the README with the method.
2. **Publish the capability matrix** — every agent × approvals / questions / jump / quota /
   write-back, gaps shown. Agent Island supports 5 agents against claims of 30; the honest
   answer to that gap is to show that a rival's "30" is mostly detection, not interaction.
3. **Fix distribution before features.** The repo is **missing the `dynamic-island` topic** —
   the 1,392-repo page this entire analysis came from. 17 downloads is a distribution failure,
   not a product one.

**Second — close the gaps that contradict the vision.** An app about authority that cannot be
driven from a keyboard is not credible.
4. **Keyboard navigation and VoiceOver** (today: 26 `onTapGesture`, 0 `Button`). `claude-notch`
   has shipped this; it is now table stakes for this position.
5. **Notarize the cask path.** Also `claude-notch`-standard, and required for Homebrew's bare
   cask name.
6. **Non-notch Macs** — adopt the proven `DynamicNotchKit` `.auto` pattern (floating style
   when there's no notch). `perch`, `claude-notch` and OpenYoink all have a fallback.

**Third — only then, new ground.**
7. **Approvals as a documented API.** `rows.json` already emits a clean 16-field per-session
   record and the binary already exposes `--decide`, `--jump-pid`, `--send-pid`,
   `--probe-remote`, `--costs-json`. Version and document it: the *audited* approval layer other
   tools can drive is a narrower, more defensible idea than a plugin host.
8. **Session resume** — still unclaimed in the direct cluster (0 of 10), though `perch` reopens
   ended sessions where they last ran.

**Do not.**
- Chase the agent count — a losing race that also corrupts the honesty claim.
- Add mail, music, crypto, pets or chat. Each spends the attention the product protects.
- Position on quota, cost analytics or spend caps. Owned by 6,088★, 11,946★ and 116★ repos.

## 7. The part a vision statement usually hides

**This is not currently a business, and the vision should not pretend otherwise.**

Every significant rival is free and permissively licensed with no funding link. Only two
pricing proofs exist in the whole category: `vibe-island`'s one-time purchase, and agent-hud's
subscription for **off-network** access — precisely the capability Agent Island has
deliberately refused by having no network at all. The honest reading is that the privacy
stance and the revenue model are in direct tension, and the privacy stance should win.

At 1 star and 17 downloads, the realistic value here is a **reputation asset**: a small,
auditable, measured piece of macOS systems work that stands up to inspection — in a category
where 1,032 repos appeared in three months, the most-starred ships default-on analytics, and
another edits your config without asking.

That is worth having built. It is not a startup, and calling it one would break the first
promise this vision makes.
