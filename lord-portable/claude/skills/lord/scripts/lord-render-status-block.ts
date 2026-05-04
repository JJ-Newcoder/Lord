#!/usr/bin/env -S npx tsx
/*
 * lord-render-status-block — emit the per-pane stage table + open-gate summary.
 *
 * Inputs:
 *   argv[2]: <session-name>
 *
 * Output: markdown to stdout. Exit 0 on success.
 */

import { promises as fs, readFileSync, accessSync } from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { spawnSync } from 'node:child_process';

const STATE_DIR = path.join(os.homedir(), '.claude', 'skills', 'lord', 'state');

interface PaneEntry {
  slice_slug?: string;
  tmux_target?: string;
  stage?: string;
  depends_on?: string[];
}

interface Manifest {
  session?: string;
  host_repo?: string;
  panes?: Record<string, PaneEntry>;
}

interface SliceRow {
  slug: string;
  status?: string;
  title?: string;
}

interface InboxRow {
  ts?: string;
  slug?: string;
  event_type?: string;
  payload?: { awaiting_input?: boolean; idle_seconds?: number } | null;
}

function readManifest(session: string): Manifest | null {
  const p = path.join(STATE_DIR, `${session}.json`);
  try {
    return JSON.parse(readFileSync(p, 'utf8')) as Manifest;
  } catch {
    return null;
  }
}

async function readInboxTail(session: string, limit = 1000): Promise<InboxRow[]> {
  const p = path.join(STATE_DIR, `${session}.inbox.jsonl`);
  let text: string;
  try {
    text = await fs.readFile(p, 'utf8');
  } catch {
    return [];
  }
  const lines = text.split('\n').filter((l) => l.trim()).slice(-limit);
  const rows: InboxRow[] = [];
  for (const line of lines) {
    try {
      rows.push(JSON.parse(line) as InboxRow);
    } catch {
      /* skip */
    }
  }
  return rows;
}

function readSliceList(hostRepo: string): Map<string, SliceRow> {
  const out = new Map<string, SliceRow>();
  const cli = path.join(hostRepo, 'scripts', 'slice-list.ts');
  try {
    accessSync(cli);
  } catch {
    return out;
  }
  const result = spawnSync('npx', ['tsx', cli, '--json'], {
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
    /* ignore */
  }
  return out;
}

function lastRowFor(rows: InboxRow[], slug: string): InboxRow | null {
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].slug === slug) return rows[i];
  }
  return null;
}

function planGateOpen(rows: InboxRow[], slug: string): boolean {
  let presented = false;
  for (const r of rows) {
    if (r.slug !== slug) continue;
    if (r.event_type === 'PLAN_PRESENTED') presented = true;
    if (presented && (r.event_type === 'STATUS_CHANGED' || r.event_type === 'CLOSED')) {
      return false;
    }
  }
  return presented;
}

function awaitingInput(row: InboxRow | null): boolean {
  return !!row?.payload?.awaiting_input;
}

function fmtTs(ts?: string, type?: string): string {
  if (!ts) return '—';
  const t = ts.length >= 16 ? ts.slice(11, 16) : ts;
  return type ? `${type} @ ${t}` : t;
}

async function main(): Promise<void> {
  const session = process.argv[2];
  if (!session) {
    process.stderr.write('usage: lord-render-status-block <session>\n');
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
  out.push(`## /lord ${manifest.session ?? session} — status`);
  out.push('');
  out.push('| Pane | Slug | Stage | Last event | Awaiting input? | Plan gate open? |');
  out.push('| --- | --- | --- | --- | --- | --- |');
  const openGates: { slug: string; deps: string[] }[] = [];
  for (const key of Object.keys(panes).sort()) {
    const pane = panes[key];
    const slug = pane.slice_slug ?? '—';
    const stage = pane.stage ?? sliceMap.get(slug)?.status ?? '—';
    const last = lastRowFor(inbox, slug);
    const lastFmt = fmtTs(last?.ts, last?.event_type);
    const awaiting = awaitingInput(last) ? 'yes' : 'no';
    const gateOpen = planGateOpen(inbox, slug);
    const tmux = pane.tmux_target ?? key;
    out.push(
      `| \`${tmux}\` | \`${slug}\` | ${stage} | ${lastFmt} | ${awaiting} | ${gateOpen ? 'yes' : 'no'} |`,
    );
    if (gateOpen) openGates.push({ slug, deps: pane.depends_on ?? [] });
  }
  out.push('');
  if (openGates.length > 0) {
    out.push('### Open gates');
    for (const g of openGates) {
      const deps = g.deps.length ? ` (held — deps: ${g.deps.join(', ')})` : '';
      out.push(`- \`${g.slug}\`${deps}`);
    }
    out.push('');
  } else {
    out.push('_No open plan gates._');
    out.push('');
  }
  process.stdout.write(out.join('\n') + '\n');
}

main().catch((err: unknown) => {
  process.stderr.write(`lord-render-status-block: ${(err as Error).message}\n`);
  process.exit(1);
});
