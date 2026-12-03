import { describe, it, expect, beforeAll } from 'vitest';
import { promises as fs } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { portalAddressCheck, DEFAULT_PORTAL_ADDRESS } from '../src/commands/doctor-portal-address.js';
import { runFix, type FixDeps } from '../src/commands/doctor-fix.js';
import { CHECK_EXPLANATIONS, gapsFromCheck } from '../src/lib/doctor-explain.js';
import { CONFIG_KEYS, validateConfigKeyValue } from '../src/lib/repo-config-keys.js';
import type { GhRunner } from '../src/lib/deploy-detect.js';
import type { Proposal } from '../src/lib/doctor-types.js';

// DevAudit-Installer#1365 — the `portal-address` doctor check: will the CI subscription check know which server to ask?

const consumer = (cfg: Record<string, unknown>) => ({ repoRoot: '/nonexistent', cfg });

/** A gh that answers `secret list`, `variable list` and the two organisation lookups. */
function gh(over: { secrets?: string[]; variables?: string[]; orgSecrets?: string[]; orgVariables?: string[]; fail?: boolean }): GhRunner {
  return async (args) => {
    if (over.fail) return { exitCode: 1, stdout: '' };
    const names = (n: string[] | undefined) => ({ exitCode: 0, stdout: JSON.stringify((n ?? []).map((name) => ({ name }))) });
    if (args[0] === 'secret') return names(over.secrets);
    if (args[0] === 'variable') return names(over.variables);
    if (String(args[1]).includes('organization-secrets')) return { exitCode: 0, stdout: JSON.stringify(over.orgSecrets ?? []) };
    if (String(args[1]).includes('organization-variables')) return { exitCode: 0, stdout: JSON.stringify(over.orgVariables ?? []) };
    return { exitCode: 1, stdout: '' };
  };
}

describe('the portal-address doctor check', () => {
  it('is ok when devaudit.base_url is set, without asking gh', async () => {
    let asked = false;
    const r = await portalAddressCheck(consumer({ devaudit: { base_url: 'https://devaudit.ai/' } }), { gh: async () => ((asked = true), { exitCode: 1, stdout: '' }) });
    expect(r).toMatchObject({ name: 'portal-address', ok: true });
    expect(asked).toBe(false);
  });

  it('is ok when the DEVAUDIT_BASE_URL secret, the variable or an organisation value supplies the address', async () => {
    for (const over of [{ secrets: ['DEVAUDIT_BASE_URL'] }, { orgSecrets: ['DEVAUDIT_BASE_URL'] }, { variables: ['DEVAUDIT_BASE_URL'] }, { orgVariables: ['DEVAUDIT_BASE_URL'] }]) {
      const r = await portalAddressCheck(consumer({ devaudit: { project_slug: 'x' } }), { gh: gh(over) });
      expect(r.ok, JSON.stringify(over)).toBe(true);
      expect(r.findings).toBeUndefined();
    }
    const variable = await portalAddressCheck(consumer({}), { gh: gh({ variables: ['DEVAUDIT_BASE_URL'] }) });
    expect(variable.detail).toContain('deprecated');
  });

  it('proposes a tier A fix when there is no address anywhere', async () => {
    const r = await portalAddressCheck(consumer({ devaudit: { project_slug: 'x', base_url: '' } }), { gh: gh({ secrets: ['DEVAUDIT_API_KEY'], variables: ['CI_RUNNER_LABEL'] }) });
    expect(r.ok).toBe(false);
    expect(r.findings).toHaveLength(1);
    expect(r.findings![0]!.remediation).toMatchObject({ id: 'set-config', tier: 'A', data: { key: 'devaudit.base_url', value: DEFAULT_PORTAL_ADDRESS } });
    expect(r.findings![0]!.remediation!.plan[0]).toContain('devaudit configure set devaudit.base_url https://devaudit.ai');
  });

  it('reports nothing as missing when gh cannot list the values', async () => {
    const r = await portalAddressCheck(consumer({}), { gh: gh({ fail: true }) });
    expect(r.ok).toBe(true);
    expect(r.detail).toContain('not checked');
    expect(r.findings).toBeUndefined();
  });

  it('has explanations for the check and the finding, and becomes one gap', async () => {
    expect(CHECK_EXPLANATIONS['portal-address']).toBeDefined();
    expect(CHECK_EXPLANATIONS['portal-address:no-portal-address']).toBeDefined();
    const r = await portalAddressCheck(consumer({}), { gh: gh({}) });
    expect(gapsFromCheck(r)).toHaveLength(1);
  });
});

describe('devaudit.base_url as a configure key', () => {
  it('is a registered key that accepts an https address and refuses anything else', () => {
    expect(CONFIG_KEYS.some((k) => k.key === 'devaudit.base_url')).toBe(true);
    expect(validateConfigKeyValue('devaudit.base_url', 'https://devaudit.ai')).toEqual({ value: 'https://devaudit.ai' });
    expect(validateConfigKeyValue('devaudit.base_url', 'http://devaudit.example').error).toContain('https');
    expect(validateConfigKeyValue('devaudit.base_url', 'devaudit.ai').error).toContain('https');
  });
});

describe('doctor --fix sets the address (tier A)', () => {
  // `configure` reads the host adapters from the installer root; the generated cli/sdlc mirror is not in a fresh checkout.
  beforeAll(() => {
    process.env['DEVAUDIT_INSTALLER_ROOT'] = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
  });
  const proposal: Proposal = {
    check: 'portal-address', subject: 'no-portal-address', detail: 'd',
    remediation: { id: 'set-config', tier: 'A', summary: 'Set devaudit.base_url', plan: ['p'], needsPortal: false, data: { key: 'devaudit.base_url', value: DEFAULT_PORTAL_ADDRESS } },
  };
  const ask = (confirm: boolean): NonNullable<FixDeps['ask']> => ({ confirm: async () => confirm, input: async () => '', select: async () => 'x', nonInteractiveReason: () => null });
  const base0 = { yes: false, dryRun: false, json: false };
  async function project(cfg: Record<string, unknown>): Promise<string> {
    const dir = await fs.mkdtemp(join(tmpdir(), 'cli-portal-address-'));
    await fs.writeFile(join(dir, 'sdlc-config.json'), JSON.stringify(cfg, null, 2));
    return dir;
  }

  it('writes devaudit.base_url after a confirmation and keeps the rest of the devaudit block', async () => {
    const dir = await project({ project_slug: 'example-app', stack: 'node', host: 'railway', node_version: '20', devaudit: { project_slug: 'example-app' } });
    const r = await runFix([proposal], { repoRoot: dir, baseUrl: '', ask: ask(true) }, base0);
    expect(r.outcomes[0]!.message).toBeTypeOf('string');
    expect(r.outcomes[0], r.outcomes[0]!.message).toMatchObject({ status: 'applied' });
    const written = JSON.parse(await fs.readFile(join(dir, 'sdlc-config.json'), 'utf-8')) as { devaudit: Record<string, string> };
    expect(written.devaudit).toEqual({ project_slug: 'example-app', base_url: 'https://devaudit.ai' });
    await fs.rm(dir, { recursive: true, force: true });
  });

  it('changes nothing when declined, and in a dry run', async () => {
    const dir = await project({ project_slug: 'example-app', stack: 'node', host: 'railway', node_version: '20' });
    const before = await fs.readFile(join(dir, 'sdlc-config.json'), 'utf-8');
    expect((await runFix([proposal], { repoRoot: dir, baseUrl: '', ask: ask(false) }, base0)).outcomes[0]!.status).toBe('unapplied');
    expect((await runFix([proposal], { repoRoot: dir, baseUrl: '', ask: ask(true) }, { ...base0, dryRun: true })).outcomes[0]!.status).toBe('planned');
    expect(await fs.readFile(join(dir, 'sdlc-config.json'), 'utf-8')).toBe(before);
    await fs.rm(dir, { recursive: true, force: true });
  });
});
