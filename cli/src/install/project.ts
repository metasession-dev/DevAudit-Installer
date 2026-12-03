import { DevAuditApiError, DevAuditClient } from '../lib/devaudit-api.js';
import { portalRefusal } from './entitlement.js';
import { NO_REMOTE_MESSAGE, repoUrlFromRemote } from '../lib/repo-url.js';
import type { InstallContext, InstallPlan, StepResult } from './types.js';

export async function findOrCreateProject(
  ctx: InstallContext,
  plan: InstallPlan,
): Promise<StepResult> {
  if (ctx.dryRun) {
    return {
      step: '5/12 Find or create DevAudit project',
      status: 'planned',
      message: `would create or find project slug='${plan.projectSlug}' on ${ctx.baseUrl}`,
    };
  }
  const client = new DevAuditClient({ token: ctx.token, baseUrl: ctx.baseUrl });
  const existing = await client.getProjectBySlug(plan.projectSlug);
  if (existing) {
    plan.projectId = existing.id;
    return {
      step: '5/12 Find or create DevAudit project',
      status: 'ok',
      message: `project '${plan.projectSlug}' already exists (id ${existing.id.slice(0, 8)}…) — skipping creation`,
      data: { projectId: existing.id, created: false },
    };
  }
  // The portal will not create a project without the repository's web address (devaudit#826).
  const repoUrl = await repoUrlFromRemote(ctx.repoRoot);
  if (!repoUrl) {
    return { step: '5/12 Find or create DevAudit project', status: 'fail', message: `cannot create project '${plan.projectSlug}': ${NO_REMOTE_MESSAGE}` };
  }
  // DevAudit-Installer#1346: the portal refuses a project for an organisation without a subscription (or at its plan
  // limit) with 402, and for a person who does not own the organisation with 403. This step runs before the config
  // file is written, so the install stops with the portal's message and nothing has been changed in the repository.
  let created;
  try {
    created = await client.createProject(plan.projectSlug, plan.projectSlug, repoUrl);
  } catch (err) {
    if (err instanceof DevAuditApiError && (err.status === 402 || err.status === 403)) throw new Error(portalRefusal(err));
    throw err;
  }
  plan.projectId = created.id;
  return {
    step: '5/12 Find or create DevAudit project',
    status: 'ok',
    message: `project '${plan.projectSlug}' created (id ${created.id.slice(0, 8)}…)`,
    data: { projectId: created.id, created: true },
  };
}
