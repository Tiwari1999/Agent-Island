#!/bin/bash
# PermissionRequest hook: ask the island, fall through to Claude's own prompt if it can't answer.
#
# Safety first — a hook that hangs freezes the session, so every failure path exits 0 with no
# output, which leaves Claude's normal permission prompt untouched.
umask 077   # tool payloads and prompts pass through /tmp; keep them private
SPOOL="${AGENTISLAND_SPOOL:-/tmp/agentisland-events.jsonl}"
DECISIONS="${AGENTISLAND_DECISIONS:-/tmp/agentisland-decisions}"
ALIVE="${AGENTISLAND_ALIVE:-/tmp/agentisland.alive}"
TIMEOUT_TENTHS="${AGENTISLAND_TIMEOUT_TENTHS:-200}"   # 20s

IFS= read -r -d '' INPUT
[ -z "$INPUT" ] && exit 0
# AskUserQuestion arrives as both a PreToolUse and a PermissionRequest. It is answered, not
# approved, and the question hook owns it — without this both fire and the approval card wins,
# so the question the user was meant to answer never appears.
case "$INPUT" in *'"tool_name"'*'"AskUserQuestion"'*) exit 0 ;; esac

# A plan takes longer to read than a shell command; give the reviewer a real window.
case "$INPUT" in *'"tool_name":"ExitPlanMode"'*)
    [ -z "$AGENTISLAND_TIMEOUT_TENTHS" ] && TIMEOUT_TENTHS=550 ;;   # a test's override still wins
esac

# No island, or a stale heartbeat, means nobody can answer — don't intercept.
[ -f "$ALIVE" ] || exit 0
now=$(date +%s)
beat=$(stat -f %m "$ALIVE" 2>/dev/null || echo 0)
[ $((now - beat)) -gt 15 ] && exit 0

id="ap-$$-${now}"
mkdir -p "$DECISIONS" 2>/dev/null
# A file here approves a shell command and /tmp is world-writable. chmod only works if we own
# the directory, so owning it is the thing to check: a directory someone else pre-created is
# one they can plant an "allow" in. Refuse it and let Claude ask the user itself.
[ -L "$DECISIONS" ] && exit 0
[ -O "$DECISIONS" ] || exit 0
chmod 700 "$DECISIONS" 2>/dev/null
printf '{"ap_request_id":"%s","payload":%s}\n' "$id" "${INPUT//$'\n'/}" >> "$SPOOL" 2>/dev/null

# The island writes $id.touched once, when the reader engages with the card; past the base
# timeout the wait continues only if that mark exists, up to a ceiling so a dead island can
# never park the session forever. The mark is written once and never refreshed: the version
# that had to be re-touched every 10s died whenever AppKit was tracking the mouse, which is
# exactly when the card is in use, and silently discarded the answer.
HARD_TENTHS="${AGENTISLAND_HOLD_HARD_TENTHS:-3000}"   # 5 min absolute ceiling
i=0
while [ "$i" -lt "$HARD_TENTHS" ]; do
    if [ "$i" -ge "$TIMEOUT_TENTHS" ] && [ ! -f "$DECISIONS/$id.touched" ]; then
        break
    fi
    if [ -f "$DECISIONS/$id" ]; then
        rm -f "$DECISIONS/$id.touched" 2>/dev/null
        # The id is ours and the directory is ours, but read the file only if it is ours too:
        # this string decides whether a shell command runs.
        [ -O "$DECISIONS/$id" ] || continue
        # Line 1 is the verdict; anything after it is the reason the user typed. Reading the
        # verdict from line 1 alone keeps an old hook working against a new app, and keeps the
        # string that decides whether a command runs separate from free text.
        body=$(cat "$DECISIONS/$id" 2>/dev/null)
        rm -f "$DECISIONS/$id" 2>/dev/null
        decision=${body%%$'\n'*}
        reason=''
        case "$body" in *$'\n'*) reason=${body#*$'\n'} ;; esac
        case "$decision" in
            allow|deny)
                # Nothing recorded which half lost an approval, so "I clicked allow and nothing
                # happened" had no evidence anywhere. Both outcomes leave a line now.
                printf '%s permission %s: %s by the island\n' "$(date -u +%FT%TZ)" "$id" "$decision" \
                    >> "${AGENTISLAND_LOG:-/tmp/agentisland.log}" 2>/dev/null
                # PermissionRequest reads decision.behavior; permissionDecision is PreToolUse's and was silently dropped.
                # A typed reason is arbitrary text, so json.dumps builds the payload: printf
                # would emit broken JSON the first time anyone typed a quote or a backslash,
                # and broken JSON here silently loses the decision the user already made.
                if [ "$decision" = deny ]; then
                    REASON="$reason" python3 -c '
import json, os, sys
r = "".join(c for c in os.environ.get("REASON", "") if c.isprintable() or c == "\n").strip()[:2000]
msg = "Denied from Agent Island" + (": " + r if r else "")
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PermissionRequest",
                                         "decision": {"behavior": "deny", "message": msg}}}))
' 2>/dev/null || printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Agent Island"}}}\n'
                else
                    printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}\n'
                fi
                exit 0 ;;
            *) exit 0 ;;
        esac
    fi
    sleep 0.1
    i=$((i + 1))
done

# Timed out: withdraw silently so Claude prompts normally.
printf '%s permission %s: timed out after %ss, Claude will ask in the terminal\n' \
    "$(date -u +%FT%TZ)" "$id" "$((i / 10))" \
    >> "${AGENTISLAND_LOG:-/tmp/agentisland.log}" 2>/dev/null
rm -f "$DECISIONS/$id.touched" 2>/dev/null
exit 0
