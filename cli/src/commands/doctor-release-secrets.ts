import { promises as fs } from 'node:fs';
import { join } from 'node:path';
import type { Remediation } from '@metasession.co/devaudit-core';
import { defaultGh, type GhRunner } from '../lib/deploy-detect.js';
import type { CheckResult, Finding } from '../lib/doctor-types.js';

/**
 * DevAudit-Installer#1357, narrowed by #1361 — `release-secrets`: the one repository secret the DevAudit installer's own
 * release workflow cannot run without, `DEVAUDIT_PUBLISH_TOKEN`. Reported only inside the installer repository (it has
 * `scripts/publish-to-portal.sh` and a `release.yml` that uses the token); absent everywhere else, so no consumer sees a
 * new check. Guidance only (tier C): the token's value is the portal's `PACKAGE_PUBLISH_TOKEN`, which only the portal
 * operator holds, so it cannot be issued from here.
 *
 * (The release read key `DEVAUDIT_RELEASE_READ_KEY` is optional since #1361: `release.yml` reads the registry back when
 * it is set and otherwise skips that step, so there is nothing to ask for.)
 *
 * Names only: it never reads a secret's value. Without a GitHub CLI session that can list secrets it says so and reports
 * nothing as missing. Non-gating like the other onboarding checks.
 */

export const RELEASE_PUBLISH_TOKEN_SECRET = 'DEVAUDIT_PUBLISH_TOKEN';

export interface ReleaseSecretsDeps {
  readonly gh?: GhRunner;
}

const guidance = (id: string, summary: string, plan: string[]): Remediation => ({ id, tier: 'C', summary, plan, needsPortal: false });

/** True inside the installer repository: the publish script exists and release.yml uses the publish token. */
export async function isInstallerRepo(repoRoot: string): Promise<boolean> {
  const script = await fs.stat(join(repoRoot, 'scripts', 'publish-to-portal.sh')).catch(() => null);
  if (script === null) return false;
  const workflow = await fs.readFile(join(repoRoot, '.github', 'workflows', 'release.yml'), 'utf-8').catch(() => '');
  return workflow.includes(RELEASE_PUBLISH_TOKEN_SECRET);
}

export async function releaseSecretsCheck(repoRoot: string, deps: ReleaseSecretsDeps = {}): Promise<CheckResult | null> {
  if (!(await isInstallerRepo(repoRoot))) return null;
  const name = 'release-secrets';
  const listed = await (deps.gh ?? defaultGh)(['secret', 'list', '--json', 'name'], repoRoot);
  let names: string[] | null = null;
  if (listed.exitCode === 0) {
    try {
      const parsed: unknown = JSON.parse(listed.stdout);
      if (Array.isArray(parsed)) names = parsed.map((x) => (x as { name?: unknown }).name).filter((n): n is string => typeof n === 'string');
    } catch {
      names = null;
    }
  }
  if (names === null) {
    return { name, ok: true, detail: 'the release secrets were not checked (the GitHub CLI cannot list secrets here)', suspectedOrigin: 'unknown' };
  }
  if (names.includes(RELEASE_PUBLISH_TOKEN_SECRET)) {
    return { name, ok: true, detail: `${RELEASE_PUBLISH_TOKEN_SECRET} is set`, suspectedOrigin: 'consumer-drift' };
  }
  const finding: Finding = {
    subject: 'publish-token-missing',
    detail: `the repository secret ${RELEASE_PUBLISH_TOKEN_SECRET} is not set, so a release cannot publish. Its value is the portal's PACKAGE_PUBLISH_TOKEN, which only the portal operator holds.`,
    remediation: guidance('set-publish-token', `Set ${RELEASE_PUBLISH_TOKEN_SECRET}`, [
      `ask the portal operator for the value of PACKAGE_PUBLISH_TOKEN, then: gh secret set ${RELEASE_PUBLISH_TOKEN_SECRET}   (you are prompted for the value; it is never printed here)`,
    ]),
  };
  return { name, ok: false, detail: `${RELEASE_PUBLISH_TOKEN_SECRET} is missing`, suspectedOrigin: 'consumer-drift', findings: [finding] };
}
