import type { Remediation } from '@metasession.co/devaudit-core';
import type { CheckResult, Finding } from '../lib/doctor-types.js';
import { resolveToken } from '../lib/auth.js';
import { DevAuditApiError, DevAuditClient, type Entitlement } from '../lib/devaudit-api.js';

/**
 * DevAudit-Installer#1346 D4 — `subscription`: does the project's organisation hold an active DevAudit subscription
 * (a paid plan, a trial included)? The portal alone decides (`GET /api/entitlement`); this check only reports what it
 * says, with the signed-in user's token and the project's slug from `sdlc-config.json`. Non-gating like the other
 * onboarding checks (a failing result never changes the exit code); CI has its own check (`check-entitlement.sh`).
 *
 *  - no token: informational, says how to sign in;
 *  - entitled: ok, with the trial end date while a trial runs;
 *  - not entitled: not ok, with the portal's message;
 *  - the portal unreachable or answering 5xx: ok with a warning finding (an outage is not the project's problem);
 *  - 401: not ok, the token is invalid;
 *  - 404: not ok, the portal does not support subscriptions yet.
 */

export interface SubscriptionDeps {
  /** The signed-in token, or null (default: `resolveToken()`). */
  readonly token?: () => Promise<{ readonly token: string; readonly baseUrl: string } | null>;
  /** The portal read (default: `DevAuditClient.getEntitlement`; tests fake it). */
  readonly entitlement?: (auth: { readonly token: string; readonly baseUrl: string }, project: string) => Promise<Entitlement>;
}

const guidance = (id: string, summary: string, plan: string[]): Remediation => ({ id, tier: 'C', summary, plan, needsPortal: false });

const defaultEntitlement = (auth: { readonly token: string; readonly baseUrl: string }, project: string): Promise<Entitlement> =>
  new DevAuditClient({ token: auth.token, baseUrl: auth.baseUrl }).getEntitlement({ project });

/** The portal's JSON `message ?? error` text of an error answer, or null. */
function said(err: DevAuditApiError): string | null {
  try {
    const parsed = JSON.parse(err.body) as { message?: unknown; error?: unknown };
    const text = parsed.message ?? parsed.error;
    return typeof text === 'string' && text.trim() !== '' ? text.trim() : null;
  } catch {
    return null;
  }
}

export async function subscriptionCheck(
  consumer: { readonly cfg: Record<string, unknown> },
  deps: SubscriptionDeps = {},
): Promise<CheckResult> {
  const name = 'subscription';
  const devaudit = consumer.cfg['devaudit'] as { project_slug?: unknown } | null | undefined;
  const slug = [devaudit?.project_slug, consumer.cfg['project_slug']].find((s): s is string => typeof s === 'string' && s !== '');
  if (slug === undefined) {
    return { name, ok: true, detail: 'no project slug in sdlc-config.json, so the subscription is not checked', suspectedOrigin: 'unknown' };
  }
  const auth = await (deps.token ?? resolveToken)();
  if (auth === null) {
    return { name, ok: true, detail: 'Sign in (`devaudit auth login`) to check the subscription.', suspectedOrigin: 'unknown' };
  }
  const read = deps.entitlement ?? defaultEntitlement;
  const finding = (subject: string, detail: string, remediation: Remediation): Finding => ({ subject, detail, remediation });
  try {
    const e = await read(auth, slug);
    if (e.entitled) {
      const trial = e.trialEndsAt ? `; trial ends ${e.trialEndsAt.slice(0, 10)}` : '';
      return { name, ok: true, detail: `active (plan ${e.planId}, organisation ${e.organisationSlug}${trial})`, suspectedOrigin: 'consumer-drift' };
    }
    const message = e.message && e.message !== '' ? e.message : 'The organisation has no active DevAudit subscription.';
    return {
      name,
      ok: false,
      detail: message,
      suspectedOrigin: 'consumer-drift',
      findings: [finding('not-entitled', message, guidance('renew-subscription', 'Renew the DevAudit subscription', ['resubscribe at https://devaudit.ai/orgs (an organisation owner can), then run devaudit doctor again']))],
    };
  } catch (err) {
    if (err instanceof DevAuditApiError) {
      if (err.status === 401) {
        const detail = 'The portal rejected your token (HTTP 401): it is invalid, expired or revoked.';
        return { name, ok: false, detail, suspectedOrigin: 'unknown', findings: [finding('token-invalid', detail, guidance('sign-in-again', 'Sign in again', ['devaudit auth login']))] };
      }
      if (err.status === 404) {
        const detail = 'This DevAudit portal does not support subscriptions yet; update the portal or contact support.';
        return { name, ok: false, detail, suspectedOrigin: 'framework', findings: [finding('portal-unsupported', detail, guidance('update-portal', 'Update the portal', ['update the DevAudit portal, or contact DevAudit support']))] };
      }
      if (err.status < 500) {
        const detail = `The portal refused the subscription check (HTTP ${err.status})${said(err) ? `: ${said(err)}` : ''}.`;
        return { name, ok: false, detail, suspectedOrigin: 'unknown', findings: [finding('refused', detail, guidance('check-access', 'Check your access to the project', ['check that your account is a member of this project\'s organisation']))] };
      }
    }
    const detail = 'The portal did not answer the subscription check (unreachable or a server error); not checked.';
    return { name, ok: true, detail, suspectedOrigin: 'unknown', findings: [finding('unreachable', detail, guidance('retry-later', 'Try again later', ['devaudit doctor   (once the portal answers)']))] };
  }
}
