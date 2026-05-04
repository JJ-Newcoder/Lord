# /lord changelog

## v3.x — LORDFIX-003 (2026-05-04) — default start-here to attached window

- `lord-tmux.sh start-here` now resolves `<host:win>` from the caller's
  `$TMUX_PANE` automatically; the positional host argument is gone. Override
  with `--window <host:win>` for the rare case where the caller is not in
  the operator's attached window (e.g. daemon-driven spawns).
- `SKILL.md` step 5 rewritten to match the new signature; the manual
  `tmux display-message -p '#S:#I'` resolution paragraph is removed.
- New regression test `scripts/test-start-here-default-window.sh` runs against
  a private tmux server (`-L lordfix003-test`) and asserts both default-window
  and `--window` override paths.

Why: the manual host-resolution step was a recurring footgun. Canon2
(round 2026-05-04) reproduced the "panes spawned into a window the operator
never sees" failure for the third time. Moving the resolution into the script
eliminates the divergence point.
