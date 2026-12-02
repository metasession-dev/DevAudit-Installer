import { join } from 'node:path';
import { syncProject } from '../update/index.js';
import { ensureDir, isDir } from '../lib/fs-utils.js';
import type { InstallContext, StepResult } from './types.js';

/**
 * DevAudit-Installer#1368 — `update` syncs the scripts and generates the workflows only into a `scripts/` and a
 * `.github/workflows/` that already exist (a project opts in by having them), so on a bare repository `install`
 * finished with no CI at all. `install` (never `update`) creates the two directories at the repository root first.
 * A directory that exists is left alone, and a dry run creates nothing.
 */
const SYNC_DIRS: readonly (readonly string[])[] = [['scripts'], ['.github', 'workflows']];

export async function missingSyncDirs(repoRoot: string): Promise<readonly string[]> {
  const missing: string[] = [];
  for (const parts of SYNC_DIRS) if (!(await isDir(join(repoRoot, ...parts)))) missing.push(parts.join('/'));
  return missing;
}

export async function syncTemplates(ctx: InstallContext): Promise<StepResult> {
  const missing = await missingSyncDirs(ctx.repoRoot);
  if (ctx.dryRun) {
    return {
      step: '11/12 Sync SDLC templates',
      status: 'planned',
      message: `would run native syncProject() against ${ctx.projectPath}${missing.length > 0 ? ` after creating ${missing.join(' and ')}` : ''}`,
    };
  }
  for (const dir of missing) await ensureDir(join(ctx.repoRoot, dir));
  const report = await syncProject(ctx.projectPath);
  return {
    step: '11/12 Sync SDLC templates',
    status: 'ok',
    message: `synced ${report.totalFilesSynced} files across ${report.sections.length} sections${missing.length > 0 ? `; created ${missing.join(' and ')}` : ''}`,
    data: { totalFilesSynced: report.totalFilesSynced },
  };
}
