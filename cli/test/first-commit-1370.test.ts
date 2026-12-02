import { describe, it, expect, afterEach } from 'vitest';
import { execFileSync } from 'node:child_process';
import { promises as fs } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { doneReport } from '../src/install/done-report.js';
import { syncGitignore } from '../src/update/gitignore.js';
import { isHuskyInitDefault, writeManaged, ManagedSyncState } from '../src/update/write-managed.js';
import type { InstallContext, InstallPlan } from '../src/install/types.js';
import type { SyncContext } from '../src/update/types.js';

// DevAudit-Installer#1370 — a new project can make its first commit and push after `install`.

const HERE = dirname(fileURLToPath(import.meta.url));
const LINT_STAGED_CONFIG = resolve(HERE, '..', '..', 'sdlc', 'files', 'stacks', 'node', 'hooks', 'lint-staged.config.mjs');

const dirs: string[] = [];
afterEach(async () => {
  while (dirs.length > 0) await fs.rm(dirs.pop()!, { recursive: true, force: true });
});

async function tmp(): Promise<string> {
  const dir = await fs.mkdtemp(join(tmpdir(), 'first-commit-1370-'));
  dirs.push(dir);
  return dir;
}

describe('1. the printed next steps use a branch the guard allows', () => {
  it('prints a chore/ branch and a chore: commit, never feat/', () => {
    const ctx = { projectName: 'example-app', projectPath: '/x', installMode: 'operator', printViewerKey: false } as unknown as InstallContext;
    const plan = { projectSlug: 'example-app' } as unknown as InstallPlan;
    const out = doneReport(ctx, plan);
    expect(out.message).toContain('git checkout -b chore/sdlc-onboarding');
    expect(out.message).toContain('git commit -m "chore: onboard example-app to Metasession SDLC"');
    expect(out.message).toContain('git push -u origin chore/sdlc-onboarding');
    expect(out.message).not.toContain('feat/');
    expect(out.data).toMatchObject({ nextBranch: 'chore/sdlc-onboarding' });
  });
});

describe('2. husky init default pre-commit is ours to replace', () => {
  it('recognises exactly the husky init output (husky 9 and husky 8)', () => {
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from('npm test\n'))).toBe(true);
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from('npm test'))).toBe(true);
    expect(isHuskyInitDefault('app/.husky/pre-commit', Buffer.from('npm test\n'))).toBe(true);
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from('#!/usr/bin/env sh\n. "$(dirname -- "$0")/_/husky.sh"\n\nnpm test\n'))).toBe(true);
  });

  it('anything else in the file, or another hook, is not the default', () => {
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from('npm test\nnpx lint-staged\n'))).toBe(false);
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from('npm run lint\n'))).toBe(false);
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from('npm test\npre-commit run --hook-stage commit "$@"\n'))).toBe(false);
    expect(isHuskyInitDefault('.husky/pre-commit', Buffer.from(''))).toBe(false);
    expect(isHuskyInitDefault('.husky/pre-push', Buffer.from('npm test\n'))).toBe(false);
  });

  async function state(root: string): Promise<ManagedSyncState> {
    return new ManagedSyncState(root, new Map(), false);
  }

  it('the sync replaces the default with the framework hook and writes no .devaudit-new', async () => {
    const root = await tmp();
    await fs.mkdir(join(root, '.husky'));
    const hook = join(root, '.husky', 'pre-commit');
    await fs.writeFile(hook, 'npm test\n');
    const outcome = await writeManaged(await state(root), hook, '#!/usr/bin/env bash\nbash scripts/sdlc-guard.sh\n', { section: '2c' });
    expect(outcome).toBe('written');
    expect(await fs.readFile(hook, 'utf8')).toContain('sdlc-guard.sh');
    await expect(fs.stat(`${hook}.devaudit-new`)).rejects.toThrow();
  });

  it('a pre-commit the user changed is still a conflict and is left alone', async () => {
    const root = await tmp();
    await fs.mkdir(join(root, '.husky'));
    const hook = join(root, '.husky', 'pre-commit');
    await fs.writeFile(hook, 'npm test\nnpm run lint\n');
    const outcome = await writeManaged(await state(root), hook, '#!/usr/bin/env bash\nbash scripts/sdlc-guard.sh\n', { section: '2c' });
    expect(outcome).toBe('conflict');
    expect(await fs.readFile(hook, 'utf8')).toBe('npm test\nnpm run lint\n');
    expect(await fs.readFile(`${hook}.devaudit-new`, 'utf8')).toContain('sdlc-guard.sh');
  });
});

describe('3. lint-staged runs eslint only when the project has an ESLint config', () => {
  /** Evaluates the real lint-staged config in `cwd` (a git repository) and returns its tasks and what it printed. */
  function load(cwd: string): { config: Record<string, string[]>; stdout: string } {
    // A file:// URL: on Windows a raw absolute path (D:\...) is not a valid ESM specifier (#1378).
    const script = `import c from ${JSON.stringify(pathToFileURL(LINT_STAGED_CONFIG).href)}; console.log('CONFIG=' + JSON.stringify(c));`;
    const stdout = execFileSync('node', ['--input-type=module', '-e', script], { cwd, encoding: 'utf8' });
    const line = stdout.split('\n').find((l) => l.startsWith('CONFIG='))!;
    return { config: JSON.parse(line.slice('CONFIG='.length)), stdout };
  }
  async function repo(): Promise<string> {
    const dir = await tmp();
    execFileSync('git', ['init', '-q', dir]);
    await fs.writeFile(join(dir, 'package.json'), '{"name":"example-app"}');
    return dir;
  }

  it('no config: prettier only, and one line says eslint was skipped', async () => {
    const { config, stdout } = load(await repo());
    expect(config['*.{ts,tsx,js,jsx}']).toEqual(['prettier --write']);
    expect(stdout).toContain('no ESLint config found, skipping eslint');
  });

  it('a root eslint.config.mjs, an .eslintrc.json or package.json eslintConfig turns eslint on', async () => {
    const a = await repo();
    await fs.writeFile(join(a, 'eslint.config.mjs'), 'export default [];\n');
    expect(load(a).config['*.{ts,tsx,js,jsx}']).toEqual(['eslint --fix', 'prettier --write']);
    expect(load(a).stdout).not.toContain('skipping eslint');

    const b = await repo();
    await fs.writeFile(join(b, '.eslintrc.json'), '{}');
    expect(load(b).config['*.{ts,tsx,js,jsx}']).toEqual(['eslint --fix', 'prettier --write']);

    const c = await repo();
    await fs.writeFile(join(c, 'package.json'), '{"name":"example-app","eslintConfig":{}}');
    expect(load(c).config['*.{ts,tsx,js,jsx}']).toEqual(['eslint --fix', 'prettier --write']);
  });

  it('a config in a package subdirectory counts (monorepo)', async () => {
    const dir = await repo();
    await fs.mkdir(join(dir, 'packages', 'web'), { recursive: true });
    await fs.writeFile(join(dir, 'packages', 'web', 'eslint.config.js'), 'export default [];\n');
    expect(load(dir).config['*.{ts,tsx,js,jsx}']).toEqual(['eslint --fix', 'prettier --write']);
  });

  it('other file types still go to prettier', async () => {
    expect(load(await repo()).config['*.{json,css,md,yml,yaml}']).toEqual(['prettier --write']);
  });
});

describe('5. the node gitignore keeps node_modules out and ends with a newline', () => {
  const ctx = (projectPath: string, stack = 'node'): SyncContext => ({ projectPath, repoRoot: projectPath, installerRoot: '/x', projectName: 'example-app', stack, host: 'railway' }) as SyncContext;

  it('a node project with no .gitignore gets node_modules/ and a final newline', async () => {
    const dir = await tmp();
    await syncGitignore(ctx(dir));
    const text = await fs.readFile(join(dir, '.gitignore'), 'utf8');
    expect(text.split('\n')).toContain('node_modules/');
    expect(text.endsWith('\n')).toBe(true);
    expect(text.endsWith('\n\n')).toBe(false);
  });

  it('an existing file without a final newline is not joined to the next entry', async () => {
    const dir = await tmp();
    await fs.writeFile(join(dir, '.gitignore'), 'dist');
    await syncGitignore(ctx(dir));
    const lines = (await fs.readFile(join(dir, '.gitignore'), 'utf8')).split('\n');
    expect(lines[0]).toBe('dist');
    expect(lines).toContain('.env.local');
    expect(lines).toContain('node_modules/');
    expect(lines.some((l) => l.includes('.env.localnode_modules'))).toBe(false);
  });

  it('any spelling already present is kept as it is, and a second run changes nothing', async () => {
    for (const spelling of ['node_modules', '/node_modules', 'node_modules/', '**/node_modules']) {
      const dir = await tmp();
      await fs.writeFile(join(dir, '.gitignore'), `${spelling}\n`);
      await syncGitignore(ctx(dir));
      const first = await fs.readFile(join(dir, '.gitignore'), 'utf8');
      expect(first.split('\n').filter((l) => /node_modules/.test(l)), spelling).toEqual([spelling]);
      const result = await syncGitignore(ctx(dir));
      expect(result.filesSynced).toBe(0);
      expect(await fs.readFile(join(dir, '.gitignore'), 'utf8')).toBe(first);
    }
  });

  it('a python project does not get node_modules/', async () => {
    const dir = await tmp();
    await syncGitignore(ctx(dir, 'python'));
    expect((await fs.readFile(join(dir, '.gitignore'), 'utf8')).split('\n')).not.toContain('node_modules/');
  });
});
