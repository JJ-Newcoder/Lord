#!/usr/bin/env -S npx tsx
/*
 * lord-daemon — long-running supervisor that drains slice_events to per-session inboxes.
 *
 * v3.0 backbone: ADR-145.
 * v3.1 (LORD-001): multi-tenant. Reads ~/.claude/skills/slice-loop/state/tenants.json
 * on startup, opens one Postgres LISTEN client per tenant via the shared
 * Excelerator listener library (which accepts a connectionString opt), and
 * tags each inbox line with `tenant_path`. Manifest matching is now scoped
 * to (tenant_path, slug) — events for slug X under tenant E never drain
 * into a session manifest pinned to tenant A.
 *
 * Backwards compatibility: manifests authored before LORD-001 have no
 * `host_repo` field. They are matched only against the Excelerator tenant
 * with a one-time deprecation log line per manifest.
 */

import { promises as fs } from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { spawn } from 'node:child_process';

import { loadTenantsWithDsn, type TenantWithDsn } from './lib/resolve-host-repo.js';

const STATE_DIR = path.join(os.homedir(), '.claude', 'skills', 'lord', 'state');
const DAEMON_LOG = path.join(STATE_DIR, 'daemon.log');
const WAKEUPS_LOG = path.join(STATE_DIR, 'orchestrator-wakeups.jsonl');
const DAEMON_CONFIG_PATH = path.join(STATE_DIR, 'daemon-config.json');
const LEGACY_EXCELERATOR = path.join(os.homedir(), 'Desktop', 'Serverio', 'Excelerator');

const WAKEUP_EVENT_TYPES = new Set([
  'PLAN_PRESENTED',
  'DRIFT_DETECTED',
  'CLOSED',
  'LIFECYCLE_VIOLATION',
  'STUCK_DETECTED',
  'STATUS_CHANGED',
  'COMMIT_LANDED',
]);

interface DaemonConfig {
  macosNotify: boolean;
  wakeupLog: boolean;
}

let daemonConfig: DaemonConfig = { macosNotify: true, wakeupLog: true };
const wakeupSeen = new Set<string>();

async function loadDaemonConfig(): Promise<void> {
  try {
    const raw = await fs.readFile(DAEMON_CONFIG_PATH, 'utf8');
    const parsed = JSON.parse(raw) as Partial<DaemonConfig>;
    daemonConfig = {
      macosNotify: parsed.macosNotify ?? true,
      wakeupLog: parsed.wakeupLog ?? true,
    };
  } catch {
    /* defaults retained */
  }
}

function isWakeupEvent(ev: SliceEvent): boolean {
  if (WAKEUP_EVENT_TYPES.has(ev.eventType)) return true;
  const payload = ev.payload;
  if (payload && typeof payload === 'object' && payload['awaiting_input'] === true) return true;
  return false;
}

function fireMacosNotification(title: string, message: string): void {
  try {
    const safeTitle = title.replace(/"/g, '\\"');
    const safeMsg = message.replace(/"/g, '\\"');
    const script = `display notification "${safeMsg}" with title "${safeTitle}"`;
    const child = spawn('osascript', ['-e', script], { stdio: 'ignore', detached: true });
    child.on('error', () => {/* swallow */});
    child.unref();
  } catch {
    /* swallow */
  }
}

async function emitWakeup(
  ev: SliceEvent,
  session: string,
): Promise<void> {
  const key = String(ev.eventId);
  if (wakeupSeen.has(key)) return;
  wakeupSeen.add(key);
  if (wakeupSeen.size > 5000) {
    const drop = wakeupSeen.values().next().value;
    if (drop !== undefined) wakeupSeen.delete(drop);
  }
  const record = {
    ts: new Date().toISOString(),
    event_id: ev.eventId,
    slug: ev.slug,
    event_type: ev.eventType,
    session,
  };
  if (daemonConfig.wakeupLog) {
    try {
      await fs.appendFile(WAKEUPS_LOG, JSON.stringify(record) + '\n', 'utf8');
    } catch {
      /* swallow */
    }
  }
  if (daemonConfig.macosNotify) {
    fireMacosNotification(
      `lord:${session}`,
      `${ev.eventType} ${ev.slug ?? ''}`.trim(),
    );
  }
}

// The shared listener library lives in Excelerator's tree (it is generic
// Postgres LISTEN/NOTIFY code; tenants do not need their own copy). The
// daemon imports it once and instantiates one client per tenant DSN.
const LISTENER_LIB =
  process.env.LORD_LISTENER_LIB ??
  path.join(LEGACY_EXCELERATOR, 'src', 'infra', 'db', 'slice-events-listener.ts');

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

type ListenerFactory = (opts?: { connectionString?: string }) => SliceEventsListener;

async function loadListenerFactory(): Promise<ListenerFactory> {
  const mod: Record<string, unknown> = await import(LISTENER_LIB);
  const candidate =
    (mod.createSliceEventsListener as ListenerFactory | undefined) ??
    (mod.createListener as ListenerFactory | undefined) ??
    (mod.default as ListenerFactory | undefined);
  if (typeof candidate !== 'function') {
    throw new Error(
      `lord-daemon: ${LISTENER_LIB} must export createSliceEventsListener / createListener / default()`,
    );
  }
  return candidate;
}

interface PaneEntry {
  slice_slug?: string;
  tmux_target?: string;
  worktree_path?: string;
}

interface Manifest {
  session?: string;
  host_repo?: string;
  panes?: Record<string, PaneEntry>;
}

interface ResolvedSlug {
  session: string;
  pane: PaneEntry;
}

const deprecationLogged = new Set<string>();

async function logDaemon(line: string): Promise<void> {
  const stamped = `[lord-daemon] ${new Date().toISOString()} ${line}\n`;
  process.stdout.write(stamped);
  try {
    await fs.appendFile(DAEMON_LOG, stamped, 'utf8');
  } catch {
    /* ignore log-write failure */
  }
}

/**
 * Resolve `slug` to a manifest within the given tenant scope. A manifest
 * matches when:
 *   • its `host_repo` field equals `tenantPath`, OR
 *   • it lacks `host_repo` AND `tenantPath` is the legacy Excelerator path
 *     (one-time deprecation note per manifest).
 */
async function resolveSlug(slug: string, tenantPath: string): Promise<ResolvedSlug | null> {
  let entries: string[];
  try {
    entries = await fs.readdir(STATE_DIR);
  } catch {
    return null;
  }
  for (const name of entries) {
    if (!name.endsWith('.json')) continue;
    if (name.endsWith('.inbox.jsonl')) continue;
    if (name === 'config.json') continue;
    const full = path.join(STATE_DIR, name);
    let manifest: Manifest;
    try {
      manifest = JSON.parse(await fs.readFile(full, 'utf8')) as Manifest;
    } catch {
      continue;
    }
    const manifestHost = manifest.host_repo;
    let inScope = false;
    if (manifestHost) {
      inScope = manifestHost === tenantPath;
    } else if (tenantPath === LEGACY_EXCELERATOR) {
      inScope = true;
      if (!deprecationLogged.has(full)) {
        deprecationLogged.add(full);
        await logDaemon(
          `manifest=${full} lacks host_repo; legacy Excelerator scope assumed (LORD-001 deprecation)`,
        );
      }
    }
    if (!inScope) continue;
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

async function consumeTenant(
  tenant: TenantWithDsn,
  factory: ListenerFactory,
  killedTargets: Set<string>,
): Promise<void> {
  let listener: SliceEventsListener;
  try {
    listener = factory({ connectionString: tenant.resolvedDsn });
  } catch (err) {
    await logDaemon(
      `tenant ${tenant.path} listener init failed: ${(err as Error).message} — skipping`,
    );
    return;
  }
  await logDaemon(`tenant ${tenant.path} listener attached (dsn redacted)`);
  try {
    for await (const ev of listener.events()) {
      if (!ev.slug) {
        await logDaemon(
          `tenant=${tenant.path} skip event_id=${ev.eventId} — event carries no slug`,
        );
        continue;
      }
      const resolved = await resolveSlug(ev.slug, tenant.path);
      if (!resolved) {
        await logDaemon(
          `tenant=${tenant.path} skip event_id=${ev.eventId} slug=${ev.slug} — no manifest claims this slug in scope`,
        );
        continue;
      }
      const { session, pane } = resolved;
      const isTerminalStatus =
        (ev.eventType === 'STATUS_CHANGED' || ev.eventType === 'CLOSED') &&
        !!ev.toStatus &&
        TERMINAL_STATUSES.has(ev.toStatus);
      const record = {
        ts: new Date().toISOString(),
        event_type: ev.eventType,
        slug: ev.slug,
        to_status: ev.toStatus,
        payload: ev.payload,
        event_id: ev.eventId,
        tenant_path: tenant.path,
        ...(isTerminalStatus && pane.worktree_path
          ? { worktree_path: pane.worktree_path }
          : {}),
      };
      await appendInbox(session, JSON.stringify(record));
      await logDaemon(
        `drained tenant=${tenant.path} → ${session}.inbox.jsonl event_id=${ev.eventId} type=${ev.eventType} slug=${ev.slug}`,
      );

      if (isWakeupEvent(ev)) {
        await emitWakeup(ev, session);
      }

      if (
        isTerminalStatus &&
        pane.tmux_target &&
        !killedTargets.has(pane.tmux_target)
      ) {
        killedTargets.add(pane.tmux_target);
        await killPane(pane.tmux_target);
        await logDaemon(
          `killed pane ${pane.tmux_target} after ${ev.eventType}→${ev.toStatus} (slug=${ev.slug}, tenant=${tenant.path})`,
        );
      }
    }
  } finally {
    await listener.close().catch(() => {
      /* ignore */
    });
  }
}

async function main(): Promise<void> {
  await fs.mkdir(STATE_DIR, { recursive: true });
  await loadDaemonConfig();
  await logDaemon(
    `starting; listener-lib=${LISTENER_LIB}; state=${STATE_DIR}; macosNotify=${daemonConfig.macosNotify}; wakeupLog=${daemonConfig.wakeupLog}`,
  );

  const factory = await loadListenerFactory();
  const tenants = await loadTenantsWithDsn();
  if (tenants.length === 0) {
    await logDaemon(
      'no tenants found in ~/.claude/skills/slice-loop/state/tenants.json — daemon idle',
    );
  } else {
    await logDaemon(
      `discovered ${tenants.length} tenant(s): ${tenants.map((t) => t.path).join(', ')}`,
    );
  }

  const killedTargets = new Set<string>();
  let shuttingDown = false;
  const shutdown = (signal: string): void => {
    if (shuttingDown) return;
    shuttingDown = true;
    void logDaemon(`received ${signal}; exiting`);
    setTimeout(() => process.exit(0), 250);
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));

  await Promise.all(tenants.map((t) => consumeTenant(t, factory, killedTargets)));
}

main().catch((err: unknown) => {
  const e = err as Error;
  process.stderr.write(`[lord-daemon] fatal: ${e.message}\n${e.stack ?? ''}\n`);
  process.exit(1);
});
