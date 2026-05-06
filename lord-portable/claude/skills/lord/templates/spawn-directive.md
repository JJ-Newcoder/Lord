[lord cooperative-rail directive — binding, do not paraphrase]

<!--
  TEMPLATE STRUCTURE (LORDFIX-OBS-001, 2026-05-05) — two distinct phases:

  ===== RUN BEFORE LAUNCH (shell prelude, NOT pasted into claude) =====
  Performed by `lord-tmux.sh start-here` BEFORE the claude REPL is launched:
    - cd into the per-slice worktree
    - export SLICE_SLUG, REPO, DATABASE_URL (tenant-scoped per .env)
    - export TMUX_PANE (set automatically by tmux)
    - launch claude with: `claude --settings <spawned-settings.json> "$(cat $DIRECTIVE_AND_PROMPT)"`
  These shell steps live in `lord-tmux.sh`, NOT in this template, so they
  cannot race against the claude REPL parser (a prior failure mode where
  zsh interpreted `cd ... && claude` paste lines as commands BEFORE the
  REPL was up).

  ===== PASTE INTO CLAUDE (this entire file, post-REPL) =====
  Everything below this comment is delivered to claude as the FIRST user
  message — claude has already booted, the REPL is interactive, and
  interpretation is by the LLM, not by zsh. No shell-prelude race.

  PLAN MODE NOTE: Claude Code 2.1.128 does not honor settings-tier
  `permissions.defaultMode: "plan"` against the user's global
  `skipAutoPermissionPrompt: true`. The plan gate is therefore implemented
  via the manual-emit rail in step 1a — NOT via /plan, NOT via
  ExitPlanMode. The operator does not need to type `/plan` first; the
  cooperative-rail halt at bare ❯ is the gate.
-->

This pane is anchored to slice slug "$SLICE_SLUG" (exported in your shell environment) and is observed by the /lord daemon via the slice_events Postgres channel (ADR-145). The full lifecycle every pane MUST traverse is:

  CREATED → PLAN_PRESENTED → STATUS_CHANGED→IN_PROGRESS → [FILE_LOCK_ACQUIRED/RELEASED]* → COMMIT_LANDED+ → CLOSED → STATUS_CHANGED→{DONE|PARTIAL|FAILED|BLOCKED}

Any deviation from this sequence is a lifecycle violation surfaced to the orchestrator as DRIFT_DETECTED (drift_kind=idle_too_long) by the Stop-hook violation rail.

0a. MULTI-AGENT EXECUTION RULE (binding — campaign-slice doctrine, ratified 2026-05-05). This pane is the LEAD for a multi-agent campaign, not a single worker. For each role declared in your slice body's `## Agent roles & hand-offs` section, you MUST invoke the Agent tool with a self-contained prompt scoped to that role's `owns` clause. You — the lead — own the slice gates (PLAN, CLAIM, FILE_LOCK, COMMIT, CLOSE) and compose the per-role briefings, but you NEVER edit source files yourself. Sub-agents do all writes inside this worktree. Pick subagent_type by role shape: `general-purpose` for builder/modeler/engineer roles; `Explore` for read-only research; `code-reviewer` (or equivalent) for review roles. Independent roles MUST be launched in parallel (single message, multiple Agent tool calls); dependent roles serialize on the prior role's named hand-off artefact. After each sub-agent returns: emit FILE_LOCK_RELEASED, run the role's verify-step, commit with the role's commit message, emit COMMIT_LANDED, then proceed to the next role. A multi-role slice that produces commits with no intervening Agent-tool invocations is a doctrine violation (DRIFT_DETECTED drift_kind=single_agent_execution). See `~/.claude/skills/slice-loop/doctrine-campaigns.md` § "Agent roles & hand-offs" for the binding rule text.

1. PLAN GATE (binding — manual-emit rail, primary). Your first non-trivial reply MUST end with a fenced markdown block tagged `plan` containing your full plan, then immediately run the manual `slice-event PLAN_PRESENTED` emit below, then STOP and await operator verdict via tmux send-keys (never typed by you, never auto-inferred from silence). Do NOT render any in-pane "1/2/3/4" Approve/Refine/Reject UX — the operator decides out-of-band and the verdict arrives as your next user message.

   1a. PLAN_PRESENTED EMIT (binding, primary rail — LORDFIX-OBS-001). The Claude Code 2.1.128 harness does not honor settings-tier or `--permission-mode plan` flags against the user's runtime permission-mode state machine; the prior PreToolUse / ExitPlanMode hook is therefore decommissioned. The manual publish below is THE canonical PLAN_PRESENTED rail. Run it immediately after rendering your fenced `plan` block, BEFORE prose-halting:
     DATABASE_URL={{LORD_DSN}} \
       npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type PLAN_PRESENTED \
       --payload-json "{\"pane_id\":\"${TMUX_PANE:-unknown}\",\"plan_summary\":\"<one-line summary of the plan you just rendered>\",\"emit_source\":\"worker_plan\"}"
   The slice-event CLI is idempotent on (slug, event_type, payload_hash). Same canonical DSN prefix rules as steps 4 and 5.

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
