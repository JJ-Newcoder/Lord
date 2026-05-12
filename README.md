# lord training-ground (host-rooted)

Sandboxed substrate for training and verifying `/lord` (and its team)
against real-project complexity without touching production. Doctrine in
`~/.claude/skills/lord/training-doctrine.md`.

## Layout

```
templates/    # frozen, scrubbed real-code clones (artco, excelerator, ...)
missions/     # authored mission corpus; one dir per mission
runs/         # per-run envelopes — one dir per mission run, v3-style shape
scripts/      # mission-run.ts, training-judge.ts, training-bench.ts
```

## Status (2026-05-12)

- Directories scaffolded.
- `missions/_template/` shipped — copy this when authoring a new mission.
- Mission corpus: 5 named in doctrine, 0 authored.
- Runner: `scripts/mission-run.ts` stubbed; implementation deferred until
  the first real mission is authored.

## Quick links

- Doctrine: `~/.claude/skills/lord/training-doctrine.md`
- Benchmark §Training-mode: `~/.claude/skills/lord/benchmark.md`
- Skill anchor: `~/.claude/skills/lord/training/README.md`
