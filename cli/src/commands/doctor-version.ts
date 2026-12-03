import type { Remediation } from '@metasession.co/devaudit-core';
import type { CheckResult, Finding } from '../lib/doctor-types.js';
import { CLI_VERSION } from '../lib/version.js';
import { resolveToken } from '../lib/auth.js';

/**
 * DevAudit-Installer#1265 — `cli-version`: a stale global install passes `doctor` and quietly syncs
 * outdated templates on `update`. This check reads the latest published `@metasession.co/devaudit-cli`
 * with a short timeout and compares it with the running CLI and with the project's
 * `devaudit_synced_version`. Non-gating: a CLI or a sync that is behind is a finding with
 * the fix, never a failure. Offline, slow, an unreadable answer, no sign-in, or
 * `DEVAUDIT_SKIP_VERSION_CHECK=1` means skipped, with no finding and no failure. It adds at most the
 * timeout to a doctor run.
 *
 * DevAudit-Installer#1346: from 2.0.0 the packages are published to the DevAudit registry
 * (`<base url>/api/npm/`), not to public npm (which stops at 1.16.0), and reading it needs the signed-in
 * token (`devaudit auth login`). Without a token the check says so and skips.
 */

export const VERSION_CHECK_TIMEOUT_MS = 3000;
/** The packument of the CLI on a DevAudit server (`dist-tags.latest` is the newest release; a prerelease is `next`). */
export const packumentUrl = (baseUrl: string): string => `${baseUrl.replace(/\/+$/, '')}/api/npm/@metasession.co/devaudit-cli`;
const DEFAULT_BASE_URL = 'https://devaudit.ai';

export interface CliVersionDeps {
  /** Test seam: the latest published version, or null when it cannot be read. */
  readonly fetchLatest?: () => Promise<string | null>;
  /** Test seam: the signed-in token and its server (default `resolveToken()`), or null when not signed in. */
  readonly auth?: () => Promise<{ readonly token: string; readonly baseUrl: string } | null>;
  /** Test seam: the running CLI's version. */
  readonly cliVersion?: string;
  readonly env?: NodeJS.ProcessEnv;
}

/** The latest published version from a DevAudit registry (`dist-tags.latest`); null on any failure, refusal or timeout. */
export async function fetchLatestCliVersion(auth: { readonly token: string; readonly baseUrl: string }, fetchImpl: typeof fetch = fetch): Promise<string | null> {
  try {
    const res = await fetchImpl(packumentUrl(auth.baseUrl), {
      headers: { accept: 'application/json', authorization: `Bearer ${auth.token}` },
      signal: AbortSignal.timeout(VERSION_CHECK_TIMEOUT_MS),
    });
    if (!res.ok) return null;
    const latest = ((await res.json()) as { 'dist-tags'?: { latest?: unknown } })['dist-tags']?.latest;
    return typeof latest === 'string' && parseVersion(latest) !== null ? latest : null;
  } catch {
    return null;
  }
}

interface Parsed {
  readonly core: readonly [number, number, number];
  readonly pre: readonly string[];
}

/** `1.14.0`, `v1.14.0`, `1.15.0-beta.1`; null for anything else. Build metadata is ignored. */
export function parseVersion(text: string): Parsed | null {
  const m = /^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$/.exec(text.trim());
  if (!m) return null;
  return { core: [Number(m[1]), Number(m[2]), Number(m[3])], pre: m[4] ? m[4].split('.') : [] };
}

/** Negative when `a` is older than `b`, 0 when equal, positive when newer (semver precedence); NaN when either is not a version. */
export function compareVersions(a: string, b: string): number {
  const x = parseVersion(a);
  const y = parseVersion(b);
  if (!x || !y) return Number.NaN;
  for (let i = 0; i < 3; i += 1) {
    const d = x.core[i]! - y.core[i]!;
    if (d !== 0) return d;
  }
  if (x.pre.length === 0 && y.pre.length === 0) return 0;
  if (x.pre.length === 0) return 1; // a release is newer than its prerelease
  if (y.pre.length === 0) return -1;
  for (let i = 0; i < Math.max(x.pre.length, y.pre.length); i += 1) {
    const p = x.pre[i];
    const q = y.pre[i];
    if (p === undefined) return -1;
    if (q === undefined) return 1;
    const pn = /^\d+$/.test(p);
    const qn = /^\d+$/.test(q);
    if (pn && qn) {
      if (Number(p) !== Number(q)) return Number(p) - Number(q);
    } else if (pn !== qn) {
      return pn ? -1 : 1;
    } else if (p !== q) {
      return p < q ? -1 : 1;
    }
  }
  return 0;
}

const guidance = (id: string, summary: string, plan: string[]): Remediation => ({ id, tier: 'C', summary, plan, needsPortal: false });

export async function cliVersionCheck(consumer: { readonly cfg: Record<string, unknown> } | null, deps: CliVersionDeps = {}): Promise<CheckResult> {
  const name = 'cli-version';
  const env = deps.env ?? process.env;
  if (env['DEVAUDIT_SKIP_VERSION_CHECK'] === '1') {
    return { name, ok: true, detail: 'skipped (DEVAUDIT_SKIP_VERSION_CHECK is set)', suspectedOrigin: 'unknown' };
  }
  let latest: string | null;
  if (deps.fetchLatest) {
    latest = await deps.fetchLatest();
  } else {
    const auth = await (deps.auth ?? resolveToken)().catch(() => null);
    if (auth === null) {
      return { name, ok: true, detail: 'skipped (sign in with `devaudit auth login` to check for a newer version: the DevAudit registry needs your token)', suspectedOrigin: 'unknown' };
    }
    const devaudit = consumer?.cfg['devaudit'] as { base_url?: unknown } | null | undefined;
    const configured = typeof devaudit?.base_url === 'string' && devaudit.base_url !== '' ? devaudit.base_url : null;
    latest = await fetchLatestCliVersion({ token: auth.token, baseUrl: configured ?? auth.baseUrl ?? DEFAULT_BASE_URL });
  }
  if (latest === null) {
    return { name, ok: true, detail: 'skipped (the DevAudit registry could not be read: offline, slow, a refused token or lapsed subscription, or an unexpected answer)', suspectedOrigin: 'unknown' };
  }
  const running = deps.cliVersion ?? CLI_VERSION;
  const synced = typeof consumer?.cfg['devaudit_synced_version'] === 'string' ? (consumer.cfg['devaudit_synced_version'] as string) : null;
  const findings: Finding[] = [];
  const cliBehind = compareVersions(running, latest) < 0;
  if (cliBehind) {
    findings.push({
      subject: 'installed-cli',
      detail: `this devaudit CLI is ${running}; the latest published is ${latest}. An \`update\` from an older CLI syncs older templates and scripts.`,
      remediation: guidance('upgrade-cli', `Use devaudit ${latest}`, [
        'npx @metasession.co/devaudit-cli@latest update   (runs the latest without installing it)',
        'or: npm install -g @metasession.co/devaudit-cli@latest',
      ]),
    });
  }
  const syncBehind = synced !== null && compareVersions(synced, latest) < 0;
  if (syncBehind) {
    findings.push({
      subject: 'synced-version',
      detail: `this project's templates were synced by ${synced}; the latest published is ${latest}.`,
      remediation: guidance('update-synced-templates', `Sync the templates from ${latest}`, [
        cliBehind ? 'npx @metasession.co/devaudit-cli@latest update   (on a fix branch; this CLI is behind too)' : 'devaudit update   (on a fix branch)',
      ]),
    });
  }
  if (findings.length === 0) {
    const where = synced !== null ? `; templates synced by ${synced}` : '';
    return { name, ok: true, detail: `devaudit ${running} is current (latest published ${latest})${where}`, suspectedOrigin: 'consumer-drift' };
  }
  // Informational: a stale CLI is guidance, never a failed run.
  const what = [cliBehind ? `CLI ${running}` : null, syncBehind ? `templates ${synced}` : null].filter((s): s is string => s !== null).join(' and ');
  return { name, ok: true, detail: `behind the latest published ${latest}: ${what}`, suspectedOrigin: 'consumer-drift', findings };
}
