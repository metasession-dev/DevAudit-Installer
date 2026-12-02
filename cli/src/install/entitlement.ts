import { DevAuditApiError, DevAuditClient } from '../lib/devaudit-api.js';
import type { InstallContext, InstallPlan, StepResult } from './types.js';

/**
 * DevAudit-Installer#1346 D4 — `install` stops, before it writes anything, when the project's organisation has no
 * active subscription. The portal alone decides (`GET /api/entitlement`).
 *
 *  - The project already exists on the portal (a re-run, or a developer joining): ask by project slug. Not entitled
 *    stops the install with the portal's message (exit 1). Nothing has been written yet: this runs before step 5.
 *  - The project does not exist yet: a personal token cannot list organisations, so the organisation is not known
 *    here. The portal decides when the project is created, and `findOrCreateProject` runs before the config file is
 *    written, so a refusal there also precedes every write (see `project.ts`).
 *
 * A portal that answers 404 predates the endpoint; an unreachable portal rethrows the network error as the other
 * install steps do.
 */

export const NO_SUBSCRIPTION_MESSAGE = 'The organisation has no active DevAudit subscription.';
export const OLD_PORTAL_MESSAGE = 'This DevAudit portal does not support subscriptions yet; update the portal or contact support.';

const STEP = '3b/12 Check subscription';

/** The sentence to show for an answer of the portal's that refuses the person: `message ?? error` of the JSON body, else the status. */
export function portalRefusal(err: DevAuditApiError): string {
  try {
    const parsed = JSON.parse(err.body) as { message?: unknown; error?: unknown };
    const text = parsed.message ?? parsed.error;
    if (typeof text === 'string' && text.trim() !== '') return text.trim();
  } catch {
    // not JSON: fall through to the status
  }
  return `the portal refused the request (HTTP ${err.status})`;
}

export async function checkSubscription(
  ctx: InstallContext,
  plan: InstallPlan,
  client: Pick<DevAuditClient, 'getProjectBySlug' | 'getEntitlement'> = new DevAuditClient({ token: ctx.token, baseUrl: ctx.baseUrl }),
): Promise<StepResult> {
  if (ctx.dryRun) {
    return { step: STEP, status: 'planned', message: `would ask ${ctx.baseUrl} whether project '${plan.projectSlug}' has an active subscription` };
  }
  try {
    if ((await client.getProjectBySlug(plan.projectSlug)) === null) {
      return { step: STEP, status: 'skipped', message: `project '${plan.projectSlug}' is new: the portal checks the organisation when the project is created` };
    }
    const e = await client.getEntitlement({ project: plan.projectSlug });
    if (!e.entitled) throw new Error(e.message && e.message !== '' ? e.message : NO_SUBSCRIPTION_MESSAGE);
    const trial = e.trialEndsAt ? `; trial ends ${e.trialEndsAt.slice(0, 10)}` : '';
    return { step: STEP, status: 'ok', message: `subscription active (plan ${e.planId}, organisation ${e.organisationSlug}${trial})` };
  } catch (err) {
    if (err instanceof DevAuditApiError) {
      if (err.status === 404) throw new Error(OLD_PORTAL_MESSAGE);
      if (err.status === 402 || err.status === 403) throw new Error(portalRefusal(err));
    }
    throw err;
  }
}
