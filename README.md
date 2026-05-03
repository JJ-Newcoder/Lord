# lord-source

Stable, git-versioned source for the `/lord` Claude Code skill. Mirrors the
pattern documented in `~/.claude/CLAUDE.md` for `slice-loop-source/`.

## Layout

```
lord-source/
└── lord-portable/
    └── claude/
        └── skills/
            └── lord/        ← canonical substrate (committed)
                ├── SKILL.md
                ├── scripts/
                ├── state/   ← gitignored (ephemeral runtime state)
                ├── com.lord.daemon.plist
                └── tsconfig.json
```

`~/.claude/skills/lord` is a symlink into `lord-portable/claude/skills/lord/`.
Edits to the substrate land here and become visible to the Claude harness on
next skill load — no re-install required.

## Gitignored runtime state

`state/*.json`, `state/*.history`, `state/*.inbox.jsonl`, `state/*.log` are
runtime ledgers (per-round histories, spawned-settings cache, Stop-hook log).
They mutate per pane invocation and carry no review value.

## Install on a fresh machine

```bash
git clone <remote> ~/Desktop/Serverio/lord-source
ln -s ~/Desktop/Serverio/lord-source/lord-portable/claude/skills/lord \
      ~/.claude/skills/lord
```
