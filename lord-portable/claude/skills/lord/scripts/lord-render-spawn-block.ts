#!/usr/bin/env -S npx tsx
/*
 * lord-render-spawn-block — emit the canonical Spawn Block markdown for a /lord session.
 *
 * Inputs:
 *   argv[2]: <session-name> (e.g. round7, canon2)
 *
 * Sources, in precedence:
 *   1. ~/.claude/skills/lord/state/<sess>.json — manifest (panes, host_repo, tmux_target)
 *   2. <host_repo>/scripts/slice-list.ts --json — slice rows (status, title) when available
 *   3. ~/.claude/skills/lord/state/<sess>.inbox.jsonl — last-event timestamp per slug
 *
 * Output: markdown to stdout. Exit 0 on success; non-zero only when the manifest is missing.
 */

import { promises as fs, readFileSync, accessSync } from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { spawnSync } from 'node:child_process';

const STATE_DIR = path.join(os.homedir(), '.claude', 'skills', 'lord', 'state');

interface PaneEntry {
  label?: string;
  slice_slug?: string;
  tmux_target?: string;
  worktree_path?: string;
  depends_on?: string[];
  stage?: string;
}

interface Manifest {
  session?: string;
  host_repo?: string;
  panes?: Record<string, PaneEntry>;
}

interface SliceRow {
  slug: string;
  title?: string;
  status?: string;
}

interface InboxRow {
  ts?: string;
  slug?: string;
  event_type?: string;
}

function readManifest(session: string): Manifest | null {
  const p = path.join(STATE_DIR, `${session}.json`);
  try {
    return JSON.parse(readFileSync(p, 'utf8')) as Manifest;
  } catch {
    return null;
  }
}

async function readInboxTail(session: string, limit = 500): Promise<InboxRow[]> {
  const p = path.join(STATE_DIR, `${session}.inbox.jsonl`);
  let text: string;
  try {
    text = await fs.readFile(p, 'utf8');
  } catch {
    return [];
  }
  const lines = text.split('\n').filter((l) => l.trim());
  const slice = lines.slice(-limit);
  const rows: InboxRow[] = [];
  for (const line of slice) {
    try {
      rows.push(JSON.parse(line) as InboxRow);
    } catch {
      /* skip malformed */
    }
  }
  return rows;
}

function readSliceList(hostRepo: string): Map<string, SliceRow> {
  const out = new Map<string, SliceRow>();
  const candidates = [
    path.join(hostRepo, 'scripts', 'slice-list.ts'),
  ];
  const exists = candidates.find((c) => {
    try {
      accessSync(c);
      return true;
    } catch {
      return false;
    }
  });
  if (!exists) return out;
  const result = spawnSync('npx', ['tsx', exists, '--json'], {
    cwd: hostRepo,
    encoding: 'utf8',
    env: {
      ...process.env,
      DATABASE_URL:
        process.env.DATABASE_URL ??
        'postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator',
    },
    timeout: 15_000,
  });
  if (result.status !== 0) return out;
  try {
    const parsed = JSON.parse(result.stdout) as SliceRow[] | { slices?: SliceRow[] };
    const rows = Array.isArray(parsed) ? parsed : parsed.slices ?? [];
    for (const r of rows) {
      if (r.slug) out.set(r.slug, r);
    }
  } catch {
    /* fallback */
  }
  return out;
}

function relHome(p: string): string {
  const h = os.homedir();
  return p.startsWith(h) ? '~' + p.slice(h.length) : p;
}

function lastEventTs(rows: InboxRow[], slug: string): string {
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].slug === slug) return rows[i].ts ?? '—';
  }
  return '—';
}

async function main(): Promise<void> {
  const session = process.argv[2];
  if (!session) {
    process.stderr.write('usage: lord-render-spawn-block <session>\n');
    process.exit(2);
  }
  const manifest = readManifest(session);
  if (!manifest) {
    process.stderr.write(`manifest not found: ${path.join(STATE_DIR, `${session}.json`)}\n`);
    process.exit(1);
  }
  const inbox = await readInboxTail(session);
  const sliceMap = manifest.host_repo ? readSliceList(manifest.host_repo) : new Map<string, SliceRow>();

  const panes = manifest.panes ?? {};
  const out: string[] = [];
  out.push(`## /lord ${manifest.session ?? session} — spawned`);
  out.push('');
  out.push('| Pane | Slug | Stage | Worktree | Last event | Deps |');
  out.push('| --- | --- | --- | --- | --- | --- |');
  for (const key of Object.keys(panes).sort()) {
    const pane = panes[key];
    const slug = pane.slice_slug ?? '—';
    const stage = pane.stage ?? sliceMap.get(slug)?.status ?? '—';
    const tmux = pane.tmux_target ?? key;
    const wt = pane.worktree_path ? relHome(pane.worktree_path) : '—';
    const last = lastEventTs(inbox, slug);
    const deps = pane.depends_on && pane.depends_on.length ? pane.depends_on.join(',') : '—';
    out.push(`| \`${tmux}\` | \`${slug}\` | ${stage} | ${wt} | ${last} | ${deps} |`);
  }
  out.push('');
  if (manifest.host_repo) out.push(`- Host repo: \`${relHome(manifest.host_repo)}\``);
  out.push(`- Manifest: \`${relHome(path.join(STATE_DIR, `${session}.json`))}\``);
  out.push(`- Inbox: \`${relHome(path.join(STATE_DIR, `${session}.inbox.jsonl`))}\``);
  out.push(`- Wakeups: \`${relHome(path.join(STATE_DIR, 'orchestrator-wakeups.jsonl'))}\``);
  out.push('');
  process.stdout.write(out.join('\n') + '\n');
}

main().catch((err: unknown) => {
  process.stderr.write(`lord-render-spawn-block: ${(err as Error).message}\n`);
  process.exit(1);
});
