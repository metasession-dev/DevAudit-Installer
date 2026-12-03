import type { Remediation } from '@metasession.co/devaudit-core';
import { defaultGh, type GhRunner } from '../lib/deploy-detect.js';
import type { CheckResult } from '../lib/doctor-types.js';

/**
 * DevAudit-Installer#1365 — `portal-address`: will the CI subscription check know which DevAudit server to ask?
 * From 2.0 the `plan` job of `ci.yml` calls `GET <base url>/api/entitlement`. The address is `devaudit.base_url` in
 * `sdlc-config.json`, else the `DEVAUDIT_BASE_URL` secret, else the deprecated repository variable of the same name. A
 * project with none of them fails `Quality Gates` with "No DevAudit base URL", so doctor says so first.
 *
 * Reported for a consumer project. Names only: it never reads a value. Repository and organisation secrets and variables
 * both count (an organisation value shared with the repository is visible to its jobs). Without a GitHub CLI session
 * that can list them it says it did not check and reports nothing as missing. The fix is tier A, applied by
 * `doctor --fix` after a confirmation: `devaudit configure set devaudit.base_url https://devaudit.ai`. A project that
 * uses a self-hosted DevAudit server sets its own address instead.
 */

export interface PortalAddressDeps {
  readonly gh?: GhRunner;
}

export const DEFAULT_PORTAL_ADDRESS = 'https://devaudit.ai';
const NAME = 'DEVAUDIT_BASE_URL';

async function listNames(gh: GhRunner, cwd: string, args: readonly string[]): Promise<string[] | null> {
  const r = await gh(args, cwd);
  if (r.exitCode !== 0) return null;
  try {
    const parsed: unknown = JSON.parse(r.stdout);
    if (!Array.isArray(parsed)) return null;
    return parsed.map((x) => (typeof x === 'string' ? x : (x as { name?: unknown } | null)?.name)).filter((n): n is string => typeof n === 'string');
  } catch {
    return null;
  }
}

export async function portalAddressCheck(
  consumer: { readonly repoRoot: string; readonly cfg: Record<string, unknown> },
  deps: PortalAddressDeps = {},
): Promise<CheckResult> {
  const name = 'portal-address';
  const configured = (consumer.cfg['devaudit'] as { base_url?: unknown } | null | undefined)?.base_url;
  if (typeof configured === 'string' && configured.trim() !== '') {
    return { name, ok: true, detail: `devaudit.base_url is ${configured.trim()}`, suspectedOrigin: 'consumer-drift' };
  }
  const gh = deps.gh ?? defaultGh;
  const secrets = await listNames(gh, consumer.repoRoot, ['secret', 'list', '--json', 'name']);
  if (secrets === null) {
    return { name, ok: true, detail: 'devaudit.base_url is not set; the DEVAUDIT_BASE_URL secret and variable were not checked (the GitHub CLI cannot list them here)', suspectedOrigin: 'unknown' };
  }
  const variables = (await listNames(gh, consumer.repoRoot, ['variable', 'list', '--json', 'name'])) ?? [];
  const orgSecrets = (await listNames(gh, consumer.repoRoot, ['api', 'repos/{owner}/{repo}/actions/organization-secrets', '--jq', '[.secrets[].name]'])) ?? [];
  const orgVariables = (await listNames(gh, consumer.repoRoot, ['api', 'repos/{owner}/{repo}/actions/organization-variables', '--jq', '[.variables[].name]'])) ?? [];
  if ([...secrets, ...orgSecrets].includes(NAME)) {
    return { name, ok: true, detail: `devaudit.base_url is not set; the ${NAME} secret supplies the address`, suspectedOrigin: 'consumer-drift' };
  }
  if ([...variables, ...orgVariables].includes(NAME)) {
    return { name, ok: true, detail: `devaudit.base_url is not set; the deprecated ${NAME} repository variable supplies the address (move it into sdlc-config.json with \`devaudit configure set devaudit.base_url <address>\`)`, suspectedOrigin: 'consumer-drift' };
  }
  const detail = `no DevAudit server address is configured: devaudit.base_url is not set and there is no ${NAME} secret or variable, so the CI subscription check fails Quality Gates with "No DevAudit base URL".`;
  const remediation: Remediation = {
    id: 'set-config',
    tier: 'A',
    summary: `Set devaudit.base_url to ${DEFAULT_PORTAL_ADDRESS} in sdlc-config.json`,
    plan: [`devaudit configure set devaudit.base_url ${DEFAULT_PORTAL_ADDRESS}   (use your own server's address if you run one)`],
    needsPortal: false,
    data: { key: 'devaudit.base_url', value: DEFAULT_PORTAL_ADDRESS },
  };
  return { name, ok: false, detail, suspectedOrigin: 'consumer-drift', findings: [{ subject: 'no-portal-address', detail, remediation }] };
}
