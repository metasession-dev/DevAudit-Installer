import { promises as fs } from 'node:fs';
import { join } from 'node:path';
import type { Remediation } from '@metasession.co/devaudit-core';
import { defaultGh, type GhRunner } from '../lib/deploy-detect.js';
import type { CheckResult, Finding } from '../lib/doctor-types.js';
import { RELEASE_PUBLISH_TOKEN_SECRET, RELEASE_READ_KEY_SECRET } from '../lib/release-read-key.js';

/**
 * DevAudit-Installer#1357 — `release-secrets`: the two repository secrets the DevAudit installer's own release
 * workflow needs. Reported only inside the installer repository (it has `scripts/publish-to-portal.sh` and a
 * `release.yml` that reads the release read key); absent everywhere else, so no consumer sees a new check.
 *
 *  - `read-key-missing`: `DEVAUDIT_RELEASE_READ_KEY` is not a repository secret. `doctor --fix` (tier B, a maintainer at
 *    a terminal with their own personal access token) issues a viewer key on the repository's DevAudit project and
 *    stores it with `gh secret set`; the value is never printed.
 *  - `publish-token-missing`: `DEVAUDIT_PUBLISH_TOKEN` is not a repository secret. Guidance only (tier C): its value is
 *    the portal's `PACKAGE_PUBLISH_TOKEN`, which only the portal operator holds.
 *
 * Names only: it never reads a secret's value. Without a GitHub CLI session that can list secrets it says so and reports
 * nothing as missing. Non-gating like the other onboarding checks.
 */

export interface ReleaseSecretsDeps {
  readonly gh?: GhRunner;
}

const guidance = (id: string, summary: string, plan: string[]): Remediation => ({ id, tier: 'C', summary, plan, needsPortal: false });

/** True inside the installer repository: the publish script exists and release.yml reads the release read key. */
export async function isInstallerRepo(repoRoot: string): Promise<boolean> {
  const script = await fs.stat(join(repoRoot, 'scripts', 'publish-to-portal.sh')).catch(() => null);
  if (script === null) return false;
  const workflow = await fs.readFile(join(repoRoot, '.github', 'workflows', 'release.yml'), 'utf-8').catch(() => '');
  return workflow.includes(RELEASE_READ_KEY_SECRET);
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
  const findings: Finding[] = [];
  if (!names.includes(RELEASE_READ_KEY_SECRET)) {
    findings.push({
      subject: 'read-key-missing',
      detail: `the repository secret ${RELEASE_READ_KEY_SECRET} is not set, so a release stops before it publishes anything (the verify steps read the DevAudit registry with it).`,
      remediation: {
        id: 'issue-release-read-key',
        tier: 'B',
        summary: `Issue a viewer key on this repository's DevAudit project and store it as ${RELEASE_READ_KEY_SECRET}`,
        plan: [
          "issues a read-only (viewer) API key named 'release-read:github-actions' on this repository's DevAudit project, with your personal access token",
          `stores it with \`gh secret set ${RELEASE_READ_KEY_SECRET}\`; the value is never printed`,
        ],
        needsPortal: true,
      },
    });
  }
  if (!names.includes(RELEASE_PUBLISH_TOKEN_SECRET)) {
    findings.push({
      subject: 'publish-token-missing',
      detail: `the repository secret ${RELEASE_PUBLISH_TOKEN_SECRET} is not set, so a release cannot publish. Its value is the portal's PACKAGE_PUBLISH_TOKEN, which only the portal operator holds.`,
      remediation: guidance('set-publish-token', `Set ${RELEASE_PUBLISH_TOKEN_SECRET}`, [
        `ask the portal operator for the value of PACKAGE_PUBLISH_TOKEN, then: gh secret set ${RELEASE_PUBLISH_TOKEN_SECRET}   (you are prompted for the value; it is never printed here)`,
      ]),
    });
  }
  if (findings.length === 0) {
    return { name, ok: true, detail: `${RELEASE_PUBLISH_TOKEN_SECRET} and ${RELEASE_READ_KEY_SECRET} are set`, suspectedOrigin: 'consumer-drift' };
  }
  return { name, ok: false, detail: `${findings.length} release secret(s) missing`, suspectedOrigin: 'consumer-drift', findings };
}
