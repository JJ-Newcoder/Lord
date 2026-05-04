/**
 * resolve-host-repo (TS twin) — host-repo + tenant resolver for lord-daemon.ts.
 *
 * Mirrors the bash helper at lib/resolve-host-repo.sh. Used by the daemon
 * to discover tenants on startup and (where a session is in scope) to
 * resolve a single host repo via the same precedence as the bash side.
 *
 * Precedence for resolveHostRepo:
 *   1. opts.hostRepo                  explicit
 *   2. LORD_HOST_REPO env             override
 *   3. config.json[<session>]         per-session pin
 *   4. opts.cwd autodetect            .cortex-slices/ + (slice:plan in pkg.json OR scripts/slice-plan.ts)
 *   5. throw                          no Excelerator fallback
 */

import { promises as fs } from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';

const STATE_DIR = path.join(os.homedir(), '.claude', 'skills', 'lord', 'state');
const CONFIG_FILE = path.join(STATE_DIR, 'config.json');
const TENANTS_FILE = path.join(
  os.homedir(),
  '.claude',
  'skills',
  'slice-loop',
  'state',
  'tenants.json',
);

export interface Tenant {
  path: string;
  db_dsn: string;
  installed_version?: string;
  installed_at_utc?: string;
}

export interface ResolveOpts {
  session?: string;
  hostRepo?: string;
  cwd?: string;
}

async function readJson<T>(p: string): Promise<T | null> {
  try {
    return JSON.parse(await fs.readFile(p, 'utf8')) as T;
  } catch {
    return null;
  }
}

async function isDir(p: string): Promise<boolean> {
  try {
    return (await fs.stat(p)).isDirectory();
  } catch {
    return false;
  }
}

async function isFile(p: string): Promise<boolean> {
  try {
    return (await fs.stat(p)).isFile();
  } catch {
    return false;
  }
}

export async function resolveHostRepo(opts: ResolveOpts = {}): Promise<string> {
  // 1. explicit
  if (opts.hostRepo) {
    if (!(await isDir(opts.hostRepo))) {
      throw new Error(`resolveHostRepo: hostRepo not a directory: ${opts.hostRepo}`);
    }
    return opts.hostRepo;
  }
  // 2. env
  const env = process.env.LORD_HOST_REPO;
  if (env) {
    if (!(await isDir(env))) {
      throw new Error(`resolveHostRepo: LORD_HOST_REPO not a directory: ${env}`);
    }
    return env;
  }
  // 3. config.json[<session>]
  if (opts.session) {
    const cfg = await readJson<{ sessions?: Record<string, { host_repo?: string }> }>(CONFIG_FILE);
    const pinned = cfg?.sessions?.[opts.session]?.host_repo;
    if (pinned && (await isDir(pinned))) return pinned;
  }
  // 4. cwd autodetect
  const cwd = opts.cwd ?? process.cwd();
  if (await isDir(path.join(cwd, '.cortex-slices'))) {
    const pkgPath = path.join(cwd, 'package.json');
    let hasSlicePlanScript = false;
    if (await isFile(pkgPath)) {
      try {
        const txt = await fs.readFile(pkgPath, 'utf8');
        if (txt.includes('"slice:plan"')) hasSlicePlanScript = true;
      } catch {
        /* ignore */
      }
    }
    const hasSlicePlanFile = await isFile(path.join(cwd, 'scripts', 'slice-plan.ts'));
    if (hasSlicePlanScript || hasSlicePlanFile) return cwd;
  }
  throw new Error(
    `resolveHostRepo: could not resolve host repo (session=${opts.session ?? '<unset>'}, cwd=${cwd}). ` +
      'Provide --host-repo, set LORD_HOST_REPO, populate ~/.claude/skills/lord/state/config.json, ' +
      'or cd into a tenant root with .cortex-slices/ + slice:plan script.',
  );
}

export async function loadTenants(): Promise<Tenant[]> {
  const j = await readJson<{ tenants?: Tenant[] }>(TENANTS_FILE);
  return j?.tenants ?? [];
}

export interface TenantWithDsn extends Tenant {
  resolvedDsn: string;
}

/**
 * Like loadTenants but applies dsn_overrides from config.json. The lord daemon
 * runs from the host so any docker-network DSN (postgres:5432) must be
 * translated to a host-reachable form (127.0.0.1:15432) — the operator does
 * that translation in config.json's `dsn_overrides` map keyed by repo path.
 */
export async function loadTenantsWithDsn(): Promise<TenantWithDsn[]> {
  const tenants = await loadTenants();
  const cfg = await readJson<{ dsn_overrides?: Record<string, string> }>(CONFIG_FILE);
  const overrides = cfg?.dsn_overrides ?? {};
  return tenants.map((t) => ({
    ...t,
    resolvedDsn: overrides[t.path] ?? t.db_dsn,
  }));
}
