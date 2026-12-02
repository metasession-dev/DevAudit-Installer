import { execa } from 'execa';
import { DevAuditClient, isActiveApiKey, type DevAuditProject } from './devaudit-api.js';
import { normalizeRemoteUrl, repoUrlFromRemote } from './repo-url.js';

/**
 * DevAudit-Installer#1346 / #1357 — the release read key: a VIEWER API key of Metasession's own DevAudit project,
 * stored as the repository secret `DEVAUDIT_RELEASE_READ_KEY` of this repository. The release workflow reads the DevAudit
 * npm registry with it to verify what it has just published (the publish token can write but not read).
 *
 * It is the one viewer key that is not personal: a CI secret, never saved to `viewer-keys.json`. Issued by
 * `devaudit doctor --fix` (tier B, the maintainer's own personal access token, at a terminal). The value goes from the
 * portal's answer to `gh secret set` on its standard input; it is never returned, logged or printed.
 */

export const RELEASE_READ_KEY_SECRET = 'DEVAUDIT_RELEASE_READ_KEY';
export const RELEASE_PUBLISH_TOKEN_SECRET = 'DEVAUDIT_PUBLISH_TOKEN';
/** The name of the key in the portal's key list. */
export const RELEASE_READ_KEY_NAME = 'release-read:github-actions';
/** Names a project when the repository's remote does not find it. */
export const RELEASE_PROJECT_ENV = 'DEVAUDIT_RELEASE_PROJECT';

export type SetSecret = (name: string, value: string, cwd: string) => Promise<{ readonly ok: boolean; readonly error?: string }>;

/** `gh secret set <name>` with the value on standard input: it never reaches argv, the environment or the output. */
export const ghSecretSet: SetSecret = async (name, value, cwd) => {
  try {
    const r = await execa('gh', ['secret', 'set', name], { cwd, input: value, reject: false, timeout: 30_000 });
    return r.exitCode === 0 ? { ok: true } : { ok: false, error: (r.stderr || 'gh secret set failed').split('\n')[0] ?? 'gh secret set failed' };
  } catch {
    return { ok: false, error: 'gh could not be run' };
  }
};

export type FindProject =
  | { readonly kind: 'found'; readonly project: DevAuditProject }
  | { readonly kind: 'ambiguous'; readonly slugs: readonly string[] }
  | { readonly kind: 'none' };

/** The portal project whose repository URL is this repository's remote; `override` (a slug) wins when it names one of the person's projects. */
export function findReleaseProject(projects: readonly DevAuditProject[], remoteUrl: string | null, override?: string): FindProject {
  if (override) {
    const named = projects.find((p) => p.slug === override);
    return named ? { kind: 'found', project: named } : { kind: 'none' };
  }
  const here = remoteUrl === null ? null : normalizeRemoteUrl(remoteUrl);
  if (here === null) return { kind: 'none' };
  const matches = projects.filter((p) => p.repo_url && normalizeRemoteUrl(p.repo_url)?.toLowerCase() === here.toLowerCase());
  if (matches.length === 1) return { kind: 'found', project: matches[0]! };
  return matches.length === 0 ? { kind: 'none' } : { kind: 'ambiguous', slugs: matches.map((m) => m.slug) };
}

export type IssueReleaseReadKeyResult =
  | { readonly kind: 'issued'; readonly slug: string; readonly revoked: boolean }
  | { readonly kind: 'project-needed'; readonly reason: 'none' | 'ambiguous'; readonly slugs: readonly string[] }
  | { readonly kind: 'exists-live'; readonly slug: string }
  | { readonly kind: 'secret-failed'; readonly slug: string; readonly error: string };

export interface IssueReleaseReadKeyOptions {
  readonly baseUrl: string;
  readonly token: string;
  readonly repoRoot: string;
  /** A slug from `DEVAUDIT_RELEASE_PROJECT` or a prompt. */
  readonly project?: string;
  /** Revoke a live key of the same name first (its value cannot be recovered). */
  readonly revokeExisting: boolean;
  readonly setSecret?: SetSecret;
  readonly remoteUrl?: () => Promise<string | null>;
}

export async function issueReleaseReadKey(opts: IssueReleaseReadKeyOptions): Promise<IssueReleaseReadKeyResult> {
  const client = new DevAuditClient({ token: opts.token, baseUrl: opts.baseUrl });
  const projects = await client.listProjects();
  const found = findReleaseProject(projects, await (opts.remoteUrl ?? (() => repoUrlFromRemote(opts.repoRoot)))(), opts.project);
  if (found.kind !== 'found') {
    return { kind: 'project-needed', reason: found.kind, slugs: found.kind === 'ambiguous' ? found.slugs : projects.map((p) => p.slug) };
  }
  const { project } = found;
  const live = (await client.listApiKeys(project.id)).filter((k) => k.name === RELEASE_READ_KEY_NAME && isActiveApiKey(k));
  if (live.length > 0 && !opts.revokeExisting) return { kind: 'exists-live', slug: project.slug };
  // The portal allows one live key of a name, and a live key's value cannot be recovered (which is why it is being
  // replaced: the secret that held it is gone), so the old one is revoked first.
  for (const key of live) {
    // eslint-disable-next-line no-await-in-loop
    await client.revokeApiKey(project.id, key.id);
  }
  const issued = await client.issueApiKey(project.id, RELEASE_READ_KEY_NAME, 'viewer');
  const stored = await (opts.setSecret ?? ghSecretSet)(RELEASE_READ_KEY_SECRET, issued.plainTextKey, opts.repoRoot);
  if (!stored.ok) {
    // The new key's value was never stored anywhere, so it is useless: revoke it rather than leave it live.
    await client.revokeApiKey(project.id, issued.id).catch(() => undefined);
    return { kind: 'secret-failed', slug: project.slug, error: stored.error ?? 'gh secret set failed' };
  }
  return { kind: 'issued', slug: project.slug, revoked: live.length > 0 };
}
