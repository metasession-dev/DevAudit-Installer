import { describe, it, expect, afterEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { isInstallerRepo, releaseSecretsCheck, RELEASE_PUBLISH_TOKEN_SECRET } from '../src/commands/doctor-release-secrets.js';
import { CHECK_EXPLANATIONS, gapsFromCheck } from '../src/lib/doctor-explain.js';

// DevAudit-Installer#1357, narrowed by #1361 — the `release-secrets` check: only the publish token, only in the installer repository.

const dirs: string[] = [];
afterEach(async () => {
  await Promise.all(dirs.splice(0).map((d) => fs.rm(d, { recursive: true, force: true })));
});

async function repo(installer: boolean): Promise<string> {
  const dir = await fs.mkdtemp(join(tmpdir(), 'cli-release-secrets-'));
  dirs.push(dir);
  if (installer) {
    await fs.mkdir(join(dir, 'scripts'), { recursive: true });
    await fs.mkdir(join(dir, '.github', 'workflows'), { recursive: true });
    await fs.writeFile(join(dir, 'scripts', 'publish-to-portal.sh'), '#!/usr/bin/env bash\n');
    await fs.writeFile(join(dir, '.github', 'workflows', 'release.yml'), `env:\n  T: \${{ secrets.${RELEASE_PUBLISH_TOKEN_SECRET} }}\n`);
  }
  return dir;
}
const secrets = (names: string[] | 'fail') => async () => (names === 'fail' ? { exitCode: 1, stdout: '' } : { exitCode: 0, stdout: JSON.stringify(names.map((name) => ({ name }))) });

describe('the release-secrets doctor check', () => {
  it('is absent outside the installer repository', async () => {
    expect(await isInstallerRepo(await repo(false))).toBe(false);
    expect(await releaseSecretsCheck(await repo(false), { gh: secrets([]) })).toBeNull();
  });

  it('is ok when the publish token exists, and does not ask for the optional release read key', async () => {
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets([RELEASE_PUBLISH_TOKEN_SECRET]) });
    expect(r).toMatchObject({ name: 'release-secrets', ok: true });
    expect(r!.findings).toBeUndefined();
    expect(JSON.stringify(r)).not.toContain('RELEASE_READ_KEY');
  });

  it('reports a missing publish token as guidance (tier C): only the portal operator holds the value', async () => {
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets(['OTHER']) });
    expect(r!.ok).toBe(false);
    expect(r!.findings!.map((f) => f.subject)).toEqual(['publish-token-missing']);
    expect(r!.findings![0]!.remediation).toMatchObject({ tier: 'C', needsPortal: false });
    expect(r!.findings![0]!.remediation!.plan.join(' ')).toContain('gh secret set DEVAUDIT_PUBLISH_TOKEN');
  });

  it('reports nothing as missing when gh cannot list secrets', async () => {
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets('fail') });
    expect(r).toMatchObject({ ok: true });
    expect(r!.detail).toContain('not checked');
    expect(r!.findings).toBeUndefined();
  });

  it('has explanations, and becomes one gap', async () => {
    for (const k of ['release-secrets', 'release-secrets:publish-token-missing']) expect(CHECK_EXPLANATIONS[k], k).toBeDefined();
    expect(CHECK_EXPLANATIONS['release-secrets:read-key-missing']).toBeUndefined();
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets([]) });
    expect(gapsFromCheck(r!)).toHaveLength(1);
  });
});
