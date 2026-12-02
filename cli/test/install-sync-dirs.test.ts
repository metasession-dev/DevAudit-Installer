import { describe, it, expect, beforeAll, afterEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import { missingSyncDirs, syncTemplates } from '../src/install/sync-templates.js';
import { syncProject } from '../src/update/index.js';
import type { InstallContext } from '../src/install/types.js';

// DevAudit-Installer#1368 — `install` creates scripts/ and .github/workflows/ so a bare repository gets CI;
// `update` still never creates them.

const HERE = dirname(fileURLToPath(import.meta.url));
const INSTALLER_ROOT = resolve(HERE, '..', '..');

const dirs: string[] = [];
afterEach(async () => {
  while (dirs.length > 0) await fs.rm(dirs.pop()!, { recursive: true, force: true });
});

async function exists(path: string): Promise<boolean> {
  return fs.stat(path).then(() => true, () => false);
}

/** A git repository with a package.json and an sdlc-config.json, and neither scripts/ nor .github/workflows/. */
async function bareRepo(): Promise<string> {
  const dir = await fs.mkdtemp(join(tmpdir(), 'install-sync-dirs-'));
  dirs.push(dir);
  execFileSync('git', ['init', '-q', dir]);
  await fs.writeFile(
    join(dir, 'package.json'),
    JSON.stringify({
      name: 'example-app',
      private: true,
      version: '0.0.0',
      devDependencies: {
        husky: '*',
        '@commitlint/cli': '*',
        '@commitlint/config-conventional': '*',
        'lint-staged': '*',
        prettier: '*',
        eslint: '*',
        typescript: '*',
        '@playwright/test': '*',
      },
    }),
  );
  await fs.writeFile(
    join(dir, 'sdlc-config.json'),
    JSON.stringify({
      project_slug: 'example-app',
      stack: 'node',
      host: 'railway',
      node_version: '20',
      runner: 'ubuntu-latest',
      working_directory: '.',
      source_dirs: 'app/ lib/',
      sast_baseline: 0,
      accepted_dep_risks: '',
      production_url_secret: 'EXAMPLE_PROD_URL',
      database_service: '',
      database_image: '',
      database_port: '',
      database_env: {},
      app_env: {},
      build_env: {},
      e2e_project: 'chromium',
      e2e_start_command: 'npm run dev',
      paths_ignore: ['SDLC/**', 'compliance/**'],
    }),
  );
  await fs.mkdir(join(dir, '.husky'), { recursive: true });
  return dir;
}

const ctx = (dir: string, dryRun: boolean): InstallContext =>
  ({ token: 't', baseUrl: 'https://devaudit.example', dryRun, repoRoot: dir, projectPath: dir }) as InstallContext;

describe('install creates the directories the sync needs (#1368)', () => {
  beforeAll(() => {
    process.env['DEVAUDIT_INSTALLER_ROOT'] = INSTALLER_ROOT;
  });

  it('names exactly the directories that are missing', async () => {
    const dir = await bareRepo();
    expect(await missingSyncDirs(dir)).toEqual(['scripts', '.github/workflows']);
    await fs.mkdir(join(dir, 'scripts'));
    expect(await missingSyncDirs(dir)).toEqual(['.github/workflows']);
    await fs.mkdir(join(dir, '.github', 'workflows'), { recursive: true });
    expect(await missingSyncDirs(dir)).toEqual([]);
  });

  it('a bare repository gets the workflows and the scripts the plan job calls', async () => {
    const dir = await bareRepo();
    const result = await syncTemplates(ctx(dir, false));
    expect(result.status).toBe('ok');
    expect(result.message).toContain('created scripts and .github/workflows');
    const ci = await fs.readFile(join(dir, '.github', 'workflows', 'ci.yml'), 'utf-8');
    expect(ci).not.toMatch(/\{\{[A-Z_]+\}\}/);
    expect(ci).toContain('bash scripts/check-entitlement.sh');
    expect(ci).toContain('bash scripts/ci-plan.sh');
    expect(await exists(join(dir, 'scripts', 'check-entitlement.sh'))).toBe(true);
    expect(await exists(join(dir, 'scripts', 'ci-plan.sh'))).toBe(true);
  });

  it('a second run changes nothing and creates nothing', async () => {
    const dir = await bareRepo();
    await syncTemplates(ctx(dir, false));
    const ciPath = join(dir, '.github', 'workflows', 'ci.yml');
    const before = await fs.readFile(ciPath, 'utf-8');
    const second = await syncTemplates(ctx(dir, false));
    expect(second.message).not.toContain('created');
    expect(await fs.readFile(ciPath, 'utf-8')).toBe(before);
  });

  it('a dry run creates neither directory and says it would', async () => {
    const dir = await bareRepo();
    const result = await syncTemplates(ctx(dir, true));
    expect(result.status).toBe('planned');
    expect(result.message).toContain('after creating scripts and .github/workflows');
    expect(await exists(join(dir, 'scripts'))).toBe(false);
    expect(await exists(join(dir, '.github'))).toBe(false);
  });

  it('update on a bare repository still creates neither directory', async () => {
    const dir = await bareRepo();
    await syncProject(dir);
    expect(await exists(join(dir, 'scripts'))).toBe(false);
    expect(await exists(join(dir, '.github', 'workflows'))).toBe(false);
  });
});
