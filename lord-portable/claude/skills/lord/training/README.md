# /lord training — anchor

This directory is the **doctrine anchor** inside the lord skill. It does
not hold mission corpus or run envelopes — those live in
`~/code/training/` to match the host-rooted convention v3 established
for `.agents/prose/runs/`.

## Authoritative files

- `~/.claude/skills/lord/training-doctrine.md` — the eleven foundational
  decisions and the directory layout. **Read this first.**
- `~/.claude/skills/lord/benchmark.md` — §Training-mode axis (T1..T5),
  mission tiers, promotion rule.

## Where things actually live

```
~/code/training/                 # training-ground root (host-rooted)
├── templates/                   # real-code clones, scrubbed, sandbox-isolated
├── missions/                    # authored corpus (M-PHANTOM-001, M-DSN-001, ...)
│   └── _template/               # canonical empty mission (the anatomy reference)
├── runs/                        # per-run envelopes (one dir per mission run)
└── scripts/                     # runner, judge, bench
```

## Status

**Doctrine canon: shipped 2026-05-12.**
**Scaffolding: directories created, `_template` mission stubbed.**
**Mission corpus: 5 named, 0 authored.** Operator authors in subsequent sessions.
**Runner (`mission-run.ts`): stubbed, not implemented.**

## What "use this" means right now

1. Read `training-doctrine.md` end-to-end.
2. Read `~/code/training/missions/_template/` to see the anatomy.
3. Author the first mission (`M-PHANTOM-001` recommended) by copying
   `_template` and filling in the four authoring files
   (`mission.json`, `mission.md`, `expected.md`, `seed.sql`).
4. Implement `scripts/mission-run.ts` against the first real mission.
   The stub declares its contract; the implementation comes when there
   is a mission to run against.

## What "do not use this" means right now

- Don't run training as a gate on lord-version promotion yet. The
  promotion rule from §7 of the doctrine is canon, but it is not
  *enforced* until the runner exists and the smoke corpus is authored.
  Until then, lord-version promotion remains operator-discretionary
  exactly as it has been.
