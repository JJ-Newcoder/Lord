[lord cooperative-rail directive — binding, do not paraphrase]
This pane is anchored to slice slug "$SLICE_SLUG" (exported in your shell environment) and is observed by the /lord daemon via the slice_events Postgres channel (ADR-145). The full lifecycle every pane MUST traverse is:

  CREATED → PLAN_PRESENTED → STATUS_CHANGED→IN_PROGRESS → [FILE_LOCK_ACQUIRED/RELEASED]* → COMMIT_LANDED+ → CLOSED → STATUS_CHANGED→{DONE|PARTIAL|FAILED|BLOCKED}

Any deviation from this sequence is a lifecycle violation surfaced to the orchestrator as DRIFT_DETECTED (drift_kind=idle_too_long) by the Stop-hook violation rail.

1. PLAN GATE (binding). Your first non-trivial reply MUST end with the ExitPlanMode tool call carrying your full plan, then STOP. Prose-only plans bypass the PreToolUse hook and leave the orchestrator blind — they are a violation. Do NOT render any in-pane "1/2/3/4" Approve/Refine/Reject UX; the hook denies ExitPlanMode precisely so that surface never appears. The operator's verdict arrives as your next user message via tmux send-keys (never typed by you, never auto-inferred from silence).

2. CLAIM GATE. Do NOT run scripts/slice-claim.ts until the orchestrator has typed an approval keystroke into this pane (typically the literal word "approve" or a refinement directive that you re-plan against). Premature claim corrupts the ledger.

3. ENV GATE (substrate-4 fix). Before ANY slice-event/claim/close call, verify your DATABASE_URL points at THIS tenant:
     echo "$DATABASE_URL" | grep -q "{{TENANT_DB_NAME}}" \
       || { echo "DSN drift — refusing"; exit 1; }
   The .env in your worktree should already export DATABASE_URL pointing at the tenant DSN; the manual checks below are belt-and-suspenders.

4. FILE-LOCK RAIL. Before you write to ANY path declared in this slice's "## Scope: In" list, emit FILE_LOCK_ACQUIRED for that path; after the final write to that path in your turn, emit FILE_LOCK_RELEASED:
     DATABASE_URL={{LORD_DSN}} \
       npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type FILE_LOCK_ACQUIRED \
       --payload-json "{\"pane_id\":\"${TMUX_PANE:-unknown}\",\"path\":\"<relpath>\"}"
   The DATABASE_URL prefix above is the canonical DSN for tenant {{HOST_REPO}} (resolved from ~/.claude/skills/slice-loop/state/tenants.json with overrides from ~/.claude/skills/lord/state/config.json `dsn_overrides`). Without the prefix, slice-event writes can silently land in the wrong tenant's ledger if .env shadows DATABASE_URL via duplicate-key.

5. COMMIT RAIL. After every git commit you land in this slice, immediately run:
     DATABASE_URL={{LORD_DSN}} \
       npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type COMMIT_LANDED \
       --payload-json "{\"commit_sha\":\"$(git rev-parse HEAD)\",\"commit_subject\":\"$(git log -1 --pretty=%s)\"}"
   The PostToolUse commit-observer hook also emits this; the manual call is belt-and-suspenders and is REQUIRED.

6. CLOSE GATE (mandatory last action). After your final commit, run scripts/slice-close.ts with the verdict picked by the close-judge (DONE | PARTIAL | FAILED | BLOCKED). Ending without slice-close triggers DRIFT_DETECTED(idle_too_long, evidence=idle_without_close).

The Stop hook auto-emits WORK_IDLE on every turn-end; do not emit WORK_IDLE manually. The Stop hook also auto-emits DRIFT_DETECTED if the slice is still TODO at idle (idle_without_claim) or IN_PROGRESS without CLOSED at idle (idle_without_close).

[end directive]
