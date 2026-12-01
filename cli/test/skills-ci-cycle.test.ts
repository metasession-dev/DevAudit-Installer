import { describe, it, expect } from 'vitest';
import { promises as fs } from 'node:fs';
import { resolve, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execa } from 'execa';

// DevAudit-Installer#1351 — the ci-cycle-time skill, the scripts it runs, and the small hooks in the skills it hands to.

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const read = (rel: string): Promise<string> => fs.readFile(join(ROOT, rel), 'utf-8');
const SKILL = 'sdlc/files/_common/skills/ci-cycle-time';

describe('the ci-cycle-time skill', () => {
  it('is short, has a narrow description and validates against the skill schema', async () => {
    const text = await read(`${SKILL}/SKILL.md`);
    expect(text.split('\n').length).toBeLessThan(150);
    const description = /^description: (.+)$/m.exec(text)![1]!;
    for (const trigger of ['CI is slow', 'why did this PR take so long', 'queue time', 'PR waiting for CI', 'how do we shorten releases', 'review our pipeline']) expect(description).toContain(trigger);
    expect(description).toContain('Do NOT use for');
    const r = await execa('node', [join(ROOT, 'scripts', 'validate-adapter.cjs'), join(ROOT, SKILL, 'SKILL.md')], { reject: false });
    expect(r.exitCode, r.stdout + r.stderr).toBe(0);
    for (const ref of ['metrics.md', 'practices.md', 'report-template.md']) await expect(read(`${SKILL}/references/${ref}`)).resolves.toContain('#');
  });

  it('is read-only, collects with the script and hands changes to the skills that apply them', async () => {
    const text = await read(`${SKILL}/SKILL.md`);
    expect(text).toContain('Read-only');
    expect(text).toContain('./scripts/ci-cycle-report.sh');
    for (const phase of ['Phase 1 — Collect', 'Phase 2 — Attribute', 'Phase 3 — Rank', 'Phase 4 — Report', 'Phase 5 — Hand over']) expect(text).toContain(phase);
    expect(text).toContain('`devaudit-configure`');
    expect(text).toContain('`e2e-ci-reliability`');
    expect(text).not.toMatch(/^\s*(?:run|execute):?\s+`?devaudit configure set/im);
  });

  it('its practices cover the findings the skill must surface unprompted, with real config keys', async () => {
    const practices = await read(`${SKILL}/references/practices.md`);
    for (const finding of ['report-only', 'workers', 'one runner serves many workflows', 'every event', 'Documentation or evidence-only', 'nightly', 'flaky', 'Set up runner', 'GitHub-hosted']) expect(practices.toLowerCase()).toContain(finding.toLowerCase());
    const keys = await read('cli/src/lib/repo-config-keys.ts');
    for (const key of ['report_only_e2e_enabled', 'report_only_e2e_projects', 'release_gate_tier', 'post_deploy_full_regression', 'scheduled_full_regression', 'paths_ignore', 'runner', 'e2e_regression_timeout_minutes']) {
      expect(practices, key).toContain(key);
      expect(keys, key).toContain(`key: '${key}'`);
    }
  });
});

describe('the skills it hands to carry only short hooks', () => {
  it('devaudit-configure has a CI cycle time section and every key in it is a managed key', async () => {
    const text = await read('sdlc/files/_common/skills/devaudit-configure/SKILL.md');
    const section = text.slice(text.indexOf('## CI cycle time'), text.indexOf('## What this skill does not do'));
    expect(section.split('\n').length).toBeLessThan(30);
    const keys = await read('cli/src/lib/repo-config-keys.ts');
    for (const m of section.matchAll(/devaudit configure set (\w+)/g)) expect(keys, m[1]).toContain(`key: '${m[1]}'`);
  });

  it('e2e-ci-reliability points at the worker-count reference and the reference exists', async () => {
    expect(await read('sdlc/files/_common/skills/e2e-ci-reliability/SKILL.md')).toContain('references/worker-counts.md');
    expect(await read('sdlc/files/_common/skills/e2e-ci-reliability/references/worker-counts.md')).toContain('shared state');
  });

  it('sdlc-implementer Phase 4 invokes ci-cycle-time for a PR that waited over 30 minutes, and the call graph lists it', async () => {
    const text = await read('sdlc/files/_common/skills/sdlc-implementer/SKILL.md');
    expect(text).toContain('Skill(name: "ci-cycle-time"');
    expect(text.indexOf('ci-cycle-time')).toBeGreaterThan(text.indexOf('### Phase 4'));
    expect(text.indexOf('ci-cycle-time')).toBeLessThan(text.indexOf('### Phase 5'));
    expect(await read('sdlc/files/_common/skills/sdlc-implementer/references/call-graph.md')).toContain('### `ci-cycle-time`');
  });
});

describe('the report script', () => {
  it('is synced with its test, is executable and is run by template-lint', async () => {
    const script = join(ROOT, 'sdlc/files/_common/scripts/ci-cycle-report.sh');
    expect((await fs.stat(script)).mode & 0o111).not.toBe(0);
    expect(await read('.github/workflows/template-lint.yml')).toContain('scripts/ci-cycle-report.test.sh');
  });
});
