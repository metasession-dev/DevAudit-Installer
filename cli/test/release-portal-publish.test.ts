import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { load as yamlLoad } from 'js-yaml';

// DevAudit-Installer#1346 WP4 — packages and public documents go to the portal, never to public npm.

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const read = (rel: string): string => readFileSync(resolve(root, rel), 'utf8');
const PACKAGES = ['plugin-sdk', 'core', 'cli', 'plugins/devaudit-plugin-prisma', 'plugins/devaudit-plugin-evidence-export', 'sdlc'];

type Step = { name?: string; run?: string; env?: Record<string, string>; 'working-directory'?: string };
type Job = { permissions?: Record<string, string>; env?: Record<string, string>; steps: Step[] };
const workflow = yamlLoad(read('.github/workflows/release.yml')) as { permissions: Record<string, string>; jobs: Record<string, Job> };
const source = read('.github/workflows/release.yml');

describe('release.yml publishes to the DevAudit portal', () => {
  it('has no public npm publishing left: no npm publish, OIDC, registry-url, NPM_TOKEN or provenance', () => {
    for (const forbidden of ['npm publish', 'id-token', 'registry-url', 'registry.npmjs.org', 'NPM_TOKEN', 'NODE_AUTH_TOKEN', '--provenance', 'Trusted Publishing']) {
      expect(source, forbidden).not.toContain(forbidden);
    }
    expect(workflow.permissions).toEqual({ contents: 'write' });
    expect(workflow.jobs['core-prerelease']!.permissions).toEqual({ contents: 'read' });
  });

  it('publishes each of the six packages with publish-to-portal.sh, in dependency order', () => {
    const steps = workflow.jobs['publish']!.steps;
    const publishing = steps.filter((s) => (s.run ?? '').includes('publish-to-portal.sh'));
    expect(publishing.map((s) => s['working-directory'])).toEqual(PACKAGES.filter((p) => p !== 'cli').slice(0, 2).concat(['cli', 'plugins/devaudit-plugin-prisma', 'plugins/devaudit-plugin-evidence-export', 'sdlc']));
    for (const s of publishing) expect(s.run).toContain('bash "${GITHUB_WORKSPACE}/scripts/publish-to-portal.sh" .');
    // the old "already published?" pre-check is gone: the publish route's 409 is the idempotency
    expect(source).not.toContain('NAME=$(jq -r .name package.json)');
    expect(source).not.toContain('npm view "${NAME}@${VER}"');
  });

  it('uses the publish token for writing; the release read key is optional and only for the verify steps (#1361)', () => {
    const job = workflow.jobs['publish']!;
    expect(job.env!['DEVAUDIT_PUBLISH_TOKEN']).toBe('${{ secrets.DEVAUDIT_PUBLISH_TOKEN }}');
    expect(job.env!['DEVAUDIT_RELEASE_READ_KEY']).toBe('${{ secrets.DEVAUDIT_RELEASE_READ_KEY }}');
    expect(job.env!['NPM_PUBLICATION_REGISTRY']).toBe('https://devaudit.ai/api/npm/');
    const configure = job.steps.findIndex((s) => s.name === 'Configure the DevAudit npm registry for verification');
    const firstVerify = job.steps.findIndex((s) => (s.run ?? '').includes('verify-npm-publication.sh'));
    expect(configure).toBeGreaterThanOrEqual(0);
    expect(configure).toBeLessThan(firstVerify);
    expect(job.steps[configure]!.run).toContain('//devaudit.ai/api/npm/:_authToken');
    // every step that needs the read key is skipped without it, and one says so; nothing fails for want of it
    const needsKey = (s: Step) => (s as Step & { if?: string }).if;
    expect(needsKey(job.steps[configure]!)).toBe("env.DEVAUDIT_RELEASE_READ_KEY != ''");
    for (const s of job.steps.filter((x) => (x.run ?? '').includes('verify-npm-publication.sh'))) expect(needsKey(s), s.name).toBe("env.DEVAUDIT_RELEASE_READ_KEY != ''");
    const note = job.steps.find((s) => s.name === 'Note that the registry read-back is skipped');
    expect(needsKey(note!)).toBe("env.DEVAUDIT_RELEASE_READ_KEY == ''");
    expect(source).not.toContain('The DEVAUDIT_RELEASE_READ_KEY secret is not set');
  });

  it('publishes the public documents after the last package and before the GitHub Release', () => {
    const names = workflow.jobs['publish']!.steps.map((s) => s.name ?? '');
    const docs = names.indexOf('Publish the public documents to the DevAudit portal');
    expect(docs).toBeGreaterThan(names.indexOf('Verify SDLC engine is installable from the DevAudit registry'));
    expect(docs).toBeLessThan(names.indexOf('Create GitHub Release'));
    expect(workflow.jobs['publish']!.steps[docs]!.run).toBe('bash scripts/publish-public-docs.sh');
  });

  it('the core prerelease publishes through the same script and verifies from the portal registry', () => {
    const job = workflow.jobs['core-prerelease']!;
    expect(job.env!['DEVAUDIT_PUBLISH_TOKEN']).toBe('${{ secrets.DEVAUDIT_PUBLISH_TOKEN }}');
    expect(job.steps.some((s) => (s.run ?? '').includes('publish-to-portal.sh'))).toBe(true);
    expect(job.steps.some((s) => s.name === 'Configure the DevAudit npm registry for verification')).toBe(true);
  });
});

describe('the packages and the delivery workflow', () => {
  it('every package publishes to the portal registry by default and no longer says access public', () => {
    for (const dir of PACKAGES) {
      const pkg = JSON.parse(read(`${dir}/package.json`)) as { publishConfig?: Record<string, string> };
      expect(pkg.publishConfig, dir).toEqual({ registry: 'https://devaudit.ai/api/npm/' });
    }
  });

  it('the delivery workflow points npm at the registry with the agent portal key, before installing the CLI, never the Anthropic key', () => {
    const text = read('sdlc/files/ci/devaudit-delivery.yml.template');
    const point = text.indexOf('name: Point npm at the DevAudit registry');
    const install = text.indexOf('name: Install Claude Code and the DevAudit CLI');
    expect(point).toBeGreaterThan(0);
    expect(point).toBeLessThan(install);
    const step = text.slice(point, install);
    expect(step).toContain('"$DEVAUDIT_API_KEY"');
    expect(step).not.toContain('ANTHROPIC');
    expect(step).not.toContain('DEVAUDIT_AGENT_API_KEY');
    expect(text).toContain('DEVAUDIT_API_KEY: ${{ secrets.DEVAUDIT_AGENT_PORTAL_KEY }}');
  });
});
