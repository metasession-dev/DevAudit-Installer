import { basename, resolve } from 'node:path';
import { resolveToken } from '../lib/auth.js';
import { resolveInstallerRoot } from '../lib/installer-root.js';
import { isDir, isFile } from '../lib/fs-utils.js';
import { readSdlcConfig } from '../lib/sdlc-config.js';
import { resolveRepoRoot } from '../lib/git-root.js';
import { logger } from '../lib/logger.js';
import { getGitProvider, type GitProvider } from '../lib/git-provider/index.js';
import { DevAuditClient } from '../lib/devaudit-api.js';
import {
  discoverPlugins,
  buildPluginContext,
  runHook,
  type LoadedPlugin,
} from '../lib/plugin/index.js';
import { runAuthProbe } from './auth-probe.js';
import { detectStack } from './detect-stack.js';
import { collectPlan } from './prompts.js';
import { clackAsker, parseTestOptions, type TestOptions } from './test-config.js';
import { describeProjectPreset, parsePresetFlag } from './guided.js';
import { InstallRefusal } from './refusal.js';
import { checkSubscription } from './entitlement.js';
import { configuredProjectSlug, isPortalReportRef, readScanHints } from './scan-hints.js';
import type { FetchLike } from '../lib/onboarding-portal.js';
import { applyOnboardingPortal } from './onboarding-apply.js';
import { writeSdlcConfig } from './write-config.js';
import { findOrCreateProject } from './project.js';
import { issueApiKey, issueViewerApiKey } from './api-key.js';
import { setGithubSecrets } from './github.js';
import { setupDelivery } from './delivery.js';
import { isComplianceMode } from '@metasession.co/devaudit-core';
import { DELIVERY_AGENT_API_SECRET, DELIVERY_AGENT_GITHUB_SECRET } from '../lib/delivery.js';
import { bootstrapHooks } from './hooks-bootstrap.js';
import { configureBranchProtection } from './branch-protection.js';
import { configureDefaultBranch } from './default-branch.js';
import { syncTemplates } from './sync-templates.js';
// `bootstrapGovernanceDocs` is no longer called from the default install
// flow; consumers invoke `devaudit bootstrap-governance` on demand. Kept
// importable so the standalone command can still use it.
import { doneReport } from './done-report.js';
import type { InstallContext, InstallMode, InstallPlan, StepResult } from './types.js';

export interface RunInstallOptions {
  readonly path?: string;
  readonly token?: string;
  readonly baseUrl?: string;
  readonly dryRun?: boolean;
  readonly nonInteractive?: boolean;
  readonly provider?: GitProvider;
  readonly plugins?: readonly LoadedPlugin[];
  /**
   * Pin the install mode explicitly. `'auto'` (default) lets `detectInstallMode`
   * decide based on probes. `'developer'` is set by the `devaudit join`
   * subcommand to force the lighter flow.
   */
  readonly mode?: 'auto' | InstallMode;
  /**
   * Re-enables the destructive steps (write sdlc-config, issue API key, set
   * GH secrets, apply branch protection) even when dev-mode detection would
   * have skipped them. The operator's rotation lane.
   */
  readonly forceTeamConfig?: boolean;
  /**
   * Append a new target to an existing multi-target `sdlc-config.json`
   * instead of refusing when the repo is already configured for a different
   * target. See #689 / #691.
   */
  readonly addTarget?: boolean;
  /** Issue the person's own viewer key (default true; `--no-viewer-key` passes false). #1099 */
  readonly viewerKey?: boolean;
  /** Print the viewer key once at the end (`--print-viewer-key`). */
  readonly printViewerKey?: boolean;
  /** Deploy host adapter (`railway`, `vercel`, `custom`, ...). See devaudit-installer#1022. */
  readonly host?: string;
  /** Test tier / release gate flags by config key (devaudit-installer#1059, #1060). */
  readonly testOptions?: Readonly<Record<string, string>>;
  /** `--preset <A|B|C|D|custom>`: apply a preset (devaudit-installer#1116 WP6). */
  readonly preset?: string;
  /** `--from-scan <file|report-id|project-slug/report-id>`: take the suggested preset and standards from a scan report. */
  readonly fromScan?: string;
  /** Test seam: the fetch used to read a saved scan report from the portal. */
  readonly scanFetch?: FetchLike;
  /** `--compliance <none|light|regulated>`: the preset by compliance mode (DevAudit-Installer#1272). */
  readonly compliance?: string;
  /** `--delivery`: set the repository up for DevAudit Delivery runs (DevAudit-Installer#1272, #1274). */
  readonly delivery?: boolean;
  /** Test seam: the environment `--delivery` reads `DEVAUDIT_AGENT_API_KEY` from. */
  readonly env?: NodeJS.ProcessEnv;
}

export interface InstallReport {
  readonly project: string;
  readonly projectPath: string;
  readonly dryRun: boolean;
  readonly steps: readonly StepResult[];
}

export async function runInstall(options: RunInstallOptions): Promise<InstallReport> {
  const log = logger();
  const projectPath = resolve(options.path ?? process.cwd());
  if (!(await isDir(projectPath))) {
    throw new Error(`Project path not found: ${projectPath}`);
  }
  const projectName = basename(projectPath);
  // Reject a bad tier / gate flag before anything is touched.
  const flagProblems = parseTestOptions((options.testOptions ?? {}) as TestOptions).errors;
  if (flagProblems.length > 0) throw new Error(flagProblems.join('\n'));
  if (options.preset !== undefined && parsePresetFlag(options.preset) === null) {
    throw new InstallRefusal(`Unknown preset "${options.preset}". Use A, B, C, D or custom.`);
  }
  // Refused (exit 2) before anything is touched: an unknown compliance mode, a mode together with a preset
  // (the mode chooses the preset), and a delivery setup with nothing to authenticate the agent with.
  if (options.compliance !== undefined) {
    if (!isComplianceMode(options.compliance)) {
      throw new InstallRefusal(`Unknown compliance mode "${options.compliance}". Use none, light or regulated.`);
    }
    if (options.preset !== undefined) {
      throw new InstallRefusal('--compliance and --preset cannot be used together: the compliance mode chooses the preset. Use one of them.');
    }
  }
  const env = options.env ?? process.env;
  const deliveryAgentApiKey = env[DELIVERY_AGENT_API_SECRET]?.trim() ?? '';
  const deliveryAgentGithubToken = env[DELIVERY_AGENT_GITHUB_SECRET]?.trim() ?? '';
  if (options.delivery) {
    if (options.addTarget) {
      throw new InstallRefusal('--delivery cannot be combined with --add-target: a repository has one delivery workflow.');
    }
    if (deliveryAgentApiKey === '') {
      throw new InstallRefusal(
        `--delivery needs the ${DELIVERY_AGENT_API_SECRET} environment variable: the key the headless agent session authenticates with, which install stores as the repository secret of the same name. Set it and run again.`,
      );
    }
  }
  // A file is read and refused (exit 2) before anything else; a saved report is read from the portal once the address is known.
  const fromPortal = options.fromScan !== undefined && (await isPortalReportRef(options.fromScan));
  let scanHints = options.fromScan !== undefined && !fromPortal ? await readScanHints(options.fromScan) : undefined;
  const auth = await resolveTokenForInstall(options);
  if (options.fromScan !== undefined && fromPortal) {
    const existingConfig = (await readSdlcConfig(projectPath)) as Record<string, unknown> | null;
    const configured = configuredProjectSlug(existingConfig);
    scanHints = await readScanHints(options.fromScan, {
      baseUrl: auth.baseUrl,
      repoRoot: projectPath,
      ...(typeof configured === 'string' && configured !== '' ? { configuredSlug: configured } : {}),
      ...(options.scanFetch ? { fetchImpl: options.scanFetch } : {}),
    });
  }
  const installerRoot = await resolveInstallerRoot();
  const repoRoot = await resolveRepoRoot(projectPath);

  // Pre-flight mode detection runs after step 3 (plan), because it needs the
  // project slug. We build a tentative ctx for steps 1–3 here with mode set to
  // 'operator' (safe default — those steps don't consult installMode anyway).
  const tentativeCtx: InstallContext = {
    projectPath,
    repoRoot,
    projectName,
    installerRoot,
    token: auth.token,
    baseUrl: auth.baseUrl,
    dryRun: Boolean(options.dryRun),
    nonInteractive: Boolean(options.nonInteractive),
    installMode: 'operator',
    addTarget: Boolean(options.addTarget),
    issueViewerKey: options.viewerKey !== false,
    printViewerKey: Boolean(options.printViewerKey),
    ...(options.host !== undefined ? { host: options.host } : {}),
    ...(options.testOptions !== undefined ? { testOptions: options.testOptions } : {}),
    ...(options.preset !== undefined ? { preset: options.preset } : {}),
    ...(options.fromScan !== undefined ? { fromScan: options.fromScan } : {}),
    ...(options.compliance !== undefined && isComplianceMode(options.compliance) ? { compliance: options.compliance } : {}),
    delivery: Boolean(options.delivery),
    ...(options.delivery ? { deliveryAgentApiKey } : {}),
    ...(options.delivery && deliveryAgentGithubToken !== '' ? { deliveryAgentGithubToken } : {}),
    ...(scanHints !== undefined ? { scanHints } : {}),
    ...(options.mode === 'developer' ? { joining: true } : {}),
  };
  banner(tentativeCtx);
  const steps: StepResult[] = [];
  steps.push(await record(log, runAuthProbe(tentativeCtx)));
  const plugins = options.plugins ?? (await discoverPlugins()).loaded;
  if (plugins.length > 0 && !tentativeCtx.dryRun) {
    const pluginCtx = await buildPluginContext({ projectPath: tentativeCtx.projectPath });
    await runHook(plugins, 'beforeInstall', pluginCtx);
  }
  const { result: detectResult, detected } = await detectStack(tentativeCtx);
  steps.push(await record(log, Promise.resolve(detectResult)));
  const plan: InstallPlan = await collectPlan(tentativeCtx, detected);
  const planStep = planSummary(plan);
  steps.push(planStep);
  log.success(`[${planStep.step}] ${planStep.message ?? ''}`);
  if (tentativeCtx.joining) log.info(describeProjectPreset(await readSdlcConfig(repoRoot)));

  const providerResolution = await resolveProvider(options, tentativeCtx);
  // Resolve install mode now that we have plan.projectSlug + (maybe) a
  // provider — see detectInstallMode for the four-bit decision rule.
  const detection = await detectInstallMode(tentativeCtx, plan, options);
  if (detection.notice) log.info(detection.notice);
  const ctx: InstallContext = { ...tentativeCtx, installMode: detection.mode };

  // DevAudit-Installer#1346 D4: nothing below writes to the repository until the organisation is known to hold a
  // subscription. An existing project is asked about first; a new one is created first (the portal refuses there),
  // and only then is sdlc-config.json written.
  steps.push(await record(log, checkSubscription(ctx, plan)));
  steps.push(await record(log, findOrCreateProject(ctx, plan)));
  steps.push(await record(log, writeSdlcConfig(ctx, plan)));
  steps.push(await record(log, issueApiKey(ctx, plan)));
  steps.push(await record(log, issueViewerApiKey(ctx, plan)));
  steps.push(await record(log, applyOnboardingPortal(ctx, plan, { ask: clackAsker })));
  if (providerResolution.provider) {
    steps.push(await record(log, setGithubSecrets(ctx, plan, providerResolution.provider)));
  } else {
    const skipped: StepResult = {
      step: '7/12 Set GitHub secrets and variables',
      status: 'skipped',
      message: providerResolution.reason ?? 'no git provider available',
    };
    steps.push(skipped);
    log.warn(`[${skipped.step}] SKIPPED ${skipped.message}`);
  }
  if (ctx.delivery) steps.push(await record(log, setupDelivery(ctx, plan, providerResolution.provider)));
  steps.push(await record(log, bootstrapHooks(ctx, plan)));
  if (providerResolution.provider) {
    steps.push(await record(log, configureDefaultBranch(ctx, providerResolution.provider)));
  } else {
    const skipped: StepResult = {
      step: '9/12 Set default branch',
      status: 'skipped',
      message: providerResolution.reason ?? 'no git provider available',
    };
    steps.push(skipped);
    log.warn(`[${skipped.step}] SKIPPED ${skipped.message}`);
  }
  if (providerResolution.provider) {
    steps.push(await record(log, configureBranchProtection(ctx, providerResolution.provider)));
  } else {
    const skipped: StepResult = {
      step: '10/12 Configure branch protection',
      status: 'skipped',
      message: providerResolution.reason ?? 'no git provider available',
    };
    steps.push(skipped);
    log.warn(`[${skipped.step}] SKIPPED ${skipped.message}`);
  }
  steps.push(await record(log, syncTemplates(ctx)));
  // Governance-doc auto-seed (v0.1.30 → v0.1.35) is now OPT-IN ONLY.
  // Operators ran `devaudit install` and the next CI push uploaded five
  // placeholder governance docs (ropa.md / dpia.md / etc.) as compliance
  // evidence on day one — the portal then read those starters as the
  // canonical answer, which they aren't. Run `devaudit bootstrap-governance`
  // explicitly when you actually want the starters on disk.
  const done = doneReport(ctx, plan);
  steps.push(done);
  log.success(`[${done.step}]`);
  log.log(done.message ?? '');
  if (plugins.length > 0 && !ctx.dryRun) {
    const pluginCtx = await buildPluginContext({ projectPath: ctx.projectPath });
    await runHook(plugins, 'afterInstall', pluginCtx);
  }
  return { project: projectName, projectPath, dryRun: ctx.dryRun, steps };
}

interface ModeDetection {
  readonly mode: InstallMode;
  readonly notice?: string;
  /** True iff all three detection bits resolved to "developer-mode". */
  readonly allBitsMatched: boolean;
}

/**
 * Decide whether this install is the operator setting up / rotating a project
 * (`'operator'`) or a developer joining an already-onboarded one (`'developer'`).
 *
 * Developer mode requires **all three** bits to hold (any failure → operator,
 * the safe default that matches today's behaviour); `RunInstallOptions.mode`
 * overrides the auto-detection (used by `devaudit join`); `forceTeamConfig`
 * pins back to operator (the operator's rotation lane).
 *
 *   1. `sdlc-config.json` exists at projectPath        — already-onboarded marker
 *   2. portal returns a project for `plan.projectSlug`  — project lives on the portal
 *   3. an `'Onboarding-issued'` API key already exists  — first install already ran
 *
 * (devaudit-installer#912) A fourth bit — "the repo has a `DEVAUDIT_USER_TOKEN`
 * secret" — was dropped: `install` no longer writes that secret (nothing in CI
 * ever consumed it; see #912), so its presence stopped being a meaningful signal
 * of anything. The three remaining bits are sufficient on their own — a project
 * with a live portal project and API key was, by construction, already installed.
 */
async function detectInstallMode(
  ctx: InstallContext,
  plan: InstallPlan,
  options: RunInstallOptions,
): Promise<ModeDetection> {
  if (options.forceTeamConfig) {
    return {
      mode: 'operator',
      allBitsMatched: false,
      notice: '--force-team-config: running operator-mode (will rewrite repo secrets + branch protection).',
    };
  }
  if (options.mode === 'developer') {
    return {
      mode: 'developer',
      allBitsMatched: true,
      notice:
        "mode=developer (pinned): destructive steps will skip — use `devaudit install --force-team-config` from the project's onboarding operator if you need to rotate team secrets.",
    };
  }
  if (options.mode === 'operator') {
    return { mode: 'operator', allBitsMatched: false };
  }
  // auto-detect ('auto' or undefined)
  if (ctx.dryRun) {
    // In dry-run we don't probe; default to operator semantics so the report
    // shows the maximum possible step set. (The new --force-team-config and
    // mode=developer cases above still take effect in dry-run.)
    return { mode: 'operator', allBitsMatched: false };
  }
  const sdlcConfigExisted = await isFile(`${ctx.repoRoot}/sdlc-config.json`);
  if (!sdlcConfigExisted) return { mode: 'operator', allBitsMatched: false };
  let projectExists = false;
  let keyExists = false;
  try {
    const client = new DevAuditClient({ token: ctx.token, baseUrl: ctx.baseUrl });
    const existing = await client.getProjectBySlug(plan.projectSlug);
    if (existing) {
      projectExists = true;
      const keys = await client.listApiKeys(existing.id);
      keyExists = keys.some((k) => k.name === 'Onboarding-issued' && k.revoked_at === null);
    }
  } catch {
    // Any portal error → fall back to operator (safe default).
    return { mode: 'operator', allBitsMatched: false };
  }
  if (!projectExists || !keyExists) return { mode: 'operator', allBitsMatched: false };
  return {
    mode: 'developer',
    allBitsMatched: true,
    notice:
      'developer mode auto-detected (project + Onboarding-issued key present): destructive steps (4, 6, 7, 9, 10) will skip. Use --force-team-config to rotate team secrets.',
  };
}

async function resolveProvider(
  options: RunInstallOptions,
  ctx: InstallContext,
): Promise<{ provider: GitProvider | null; reason?: string }> {
  if (options.provider) return { provider: options.provider };
  try {
    return { provider: await getGitProvider(ctx.projectPath) };
  } catch (err) {
    return { provider: null, reason: (err as Error).message };
  }
}

async function resolveTokenForInstall(options: RunInstallOptions): Promise<{ token: string; baseUrl: string }> {
  if (options.token) {
    return { token: options.token, baseUrl: options.baseUrl ?? 'https://devaudit.ai' };
  }
  const resolved = await resolveToken();
  if (!resolved) {
    throw new Error(
      'No DevAudit token found. Set DEVAUDIT_USER_TOKEN, pass --token, or run `devaudit auth login` first.',
    );
  }
  return { token: resolved.token, baseUrl: options.baseUrl ?? resolved.baseUrl };
}

async function record(log: ReturnType<typeof logger>, p: Promise<StepResult>): Promise<StepResult> {
  const result = await p;
  const tag = `[${result.step}]`;
  const msg = result.message ?? '';
  if (result.status === 'ok') log.success(`${tag} ${msg}`);
  else if (result.status === 'warn') log.warn(`${tag} ${msg}`);
  else if (result.status === 'skipped') log.info(`${tag} SKIPPED ${msg}`);
  else if (result.status === 'planned') log.info(`${tag} [dry-run] ${msg}`);
  else log.error(`${tag} ${msg}`);
  return result;
}

function planSummary(plan: InstallPlan): StepResult {
  return {
    step: '3/12 Configure',
    status: 'ok',
    message: `slug=${plan.projectSlug} runtime=${plan.runtimeVersion}`,
    data: { ...plan },
  };
}

function banner(ctx: InstallContext): void {
  const log = logger();
  log.log('');
  log.info(`Metasession SDLC Onboarding`);
  log.log(`  Consumer:  ${ctx.projectName}`);
  log.log(`  Path:      ${ctx.projectPath}`);
  log.log(`  DevAudit:  ${ctx.baseUrl}`);
  if (ctx.dryRun) log.warn('  DRY RUN — no mutations will be performed');
  log.log('');
}
