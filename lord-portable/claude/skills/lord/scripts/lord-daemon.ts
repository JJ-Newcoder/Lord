#!/usr/bin/env -S npx tsx
/*
 * lord-daemon — long-running supervisor that drains slice_events to per-session inboxes.
 *
 * Round7 Option-A backbone (Ref: ADR-145).
 * Subscribes to the Postgres `slice_event` channel via the listener library
 * (sibling slice ROUND7-002 → src/infra/db/slice-events-listener.ts) and
 * appends one JSONL line per event to ~/.claude/skills/lord/state/<sess>.inbox.jsonl,
 * where <sess> is resolved by scanning manifest files in the same state dir for
 * the slug emitted with the event.
 *
 * The orchestrator drains these inboxes on each operator turn — see SKILL.md v3.0.
 */

import { promises as fs } from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { spawn } from 'node:child_process';

const STATE_DIR = path.join(os.homedir(), '.claude', 'skills', 'lord', 'state');

const LISTENER_LIB =
  process.env.LORD_LISTENER_LIB ??
  path.join(
    os.homedir(),
    'Desktop',
    'Serverio',
    'Excelerator',
    'src',
    'infra',
    'db',
    'slice-events-listener.ts',
  );

interface SliceEvent {
  slug: string | null;
  eventType: string;
  toStatus: string | null;
  payload: Record<string, unknown> | null;
  eventId: number | string;
}

interface SliceEventsListener {
  events(): AsyncIterable<SliceEvent>;
  close(): Promise<void>;
}

async function loadListener(): Promise<SliceEventsListener> {
  const mod: Record<string, unknown> = await import(LISTENER_LIB);
  const candidate =
    (mod.createListener as (() => SliceEventsListener) | undefined) ??
    (mod.createSliceEventsListener as (() => SliceEventsListener) | undefined) ??
    (mod.default as (() => SliceEventsListener) | undefined);
  if (typeof candidate !== 'function') {
    throw new Error(
      `lord-daemon: ${LISTENER_LIB} must export createListener / createSliceEventsListener / default()`,
    );
  }
  return candidate();
}

interface PaneEntry {
  slice_slug?: string;
  tmux_target?: string;
}

interface ResolvedSlug {
  session: string;
  pane: PaneEntry;
}

async function resolveSlug(slug: string): Promise<ResolvedSlug | null> {
  let entries: string[];
  try {
    entries = await fs.readdir(STATE_DIR);
  } catch {
    return null;
  }
  for (const name of entries) {
    if (!name.endsWith('.json')) continue;
    if (name.endsWith('.inbox.jsonl')) continue;
    const full = path.join(STATE_DIR, name);
    let manifest: { session?: string; panes?: Record<string, PaneEntry> };
    try {
      manifest = JSON.parse(await fs.readFile(full, 'utf8'));
    } catch {
      continue;
    }
    const panes = manifest.panes ?? {};
    for (const key of Object.keys(panes)) {
      if (panes[key]?.slice_slug === slug) {
        return {
          session: manifest.session ?? path.basename(name, '.json'),
          pane: panes[key],
        };
      }
    }
  }
  return null;
}

const TERMINAL_STATUSES = new Set(['DONE', 'PARTIAL', 'FAILED', 'BLOCKED']);

function killPane(target: string): Promise<void> {
  return new Promise((resolve) => {
    const child = spawn('tmux', ['kill-pane', '-t', target], { stdio: 'ignore' });
    child.on('close', () => resolve());
    child.on('error', () => resolve());
  });
}

async function appendInbox(session: string, line: string): Promise<void> {
  const inboxPath = path.join(STATE_DIR, `${session}.inbox.jsonl`);
  await fs.appendFile(inboxPath, line + '\n', 'utf8');
}

function log(msg: string): void {
  process.stdout.write(`[lord-daemon] ${new Date().toISOString()} ${msg}\n`);
}

async function main(): Promise<void> {
  await fs.mkdir(STATE_DIR, { recursive: true });
  log(`starting; listener=${LISTENER_LIB}; state=${STATE_DIR}`);

  const listener = await loadListener();
  let shuttingDown = false;
  const shutdown = (signal: string): void => {
    if (shuttingDown) return;
    shuttingDown = true;
    log(`received ${signal}; closing listener`);
    listener
      .close()
      .catch((err) => log(`close error: ${(err as Error).message}`))
      .finally(() => process.exit(0));
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));

  for await (const ev of listener.events()) {
    if (!ev.slug) {
      log(`skip event_id=${ev.eventId} — event carries no slug`);
      continue;
    }
    const resolved = await resolveSlug(ev.slug);
    if (!resolved) {
      log(`skip event_id=${ev.eventId} slug=${ev.slug} — no manifest claims this slug`);
      continue;
    }
    const { session, pane } = resolved;
    const record = {
      ts: new Date().toISOString(),
      event_type: ev.eventType,
      slug: ev.slug,
      to_status: ev.toStatus,
      payload: ev.payload,
      event_id: ev.eventId,
    };
    const line = JSON.stringify(record);
    await appendInbox(session, line);
    log(`drained → ${session}.inbox.jsonl event_id=${ev.eventId} type=${ev.eventType} slug=${ev.slug}`);

    if (
      ev.eventType === 'STATUS_CHANGED' &&
      ev.toStatus &&
      TERMINAL_STATUSES.has(ev.toStatus) &&
      pane.tmux_target
    ) {
      await killPane(pane.tmux_target);
      log(`killed pane ${pane.tmux_target} after STATUS_CHANGED→${ev.toStatus} (slug=${ev.slug})`);
    }
  }
}

main().catch((err: unknown) => {
  const e = err as Error;
  process.stderr.write(`[lord-daemon] fatal: ${e.message}\n${e.stack ?? ''}\n`);
  process.exit(1);
});
