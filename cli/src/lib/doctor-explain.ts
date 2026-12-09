import { findingToGap, type Gap, type GapExplanation } from '@metasession.co/devaudit-core';
import type { CheckResult, Finding } from './doctor-types.js';

/**
 * DevAudit-Installer#1116 WP4 — what each `devaudit doctor` check means, in plain words, and what to do
 * when it has no repair of its own. `doctor --json` turns every non-ok check into gaps with it, and
 * `doctor --explain` (a later work package) prints it. Every check doctor can emit has an entry; a test
 * fails when a new check has none.
 */
export const CHECK_EXPLANATIONS: Readonly<Record<string, GapExplanation>> = {
  // ---- required tools (gating) ----
  node: {
    title: 'Node.js is missing or too old',
    why: "DevAudit's command line and the generated hooks need Node.js 22 or newer.",
    guidance: 'Install Node.js 22 or newer (https://nodejs.org) and run `devaudit doctor` again.',
  },
  git: {
    title: 'git is missing',
    why: 'DevAudit reads your branches, commits and history with git.',
    guidance: 'Install git and make sure it is on your PATH, then run `devaudit doctor` again.',
  },
  gh: {
    title: 'The GitHub CLI is missing',
    why: 'DevAudit uses the GitHub CLI (`gh`) to read and set repository secrets, branch protection and workflow runs.',
    guidance: 'Install the GitHub CLI (https://cli.github.com), run `gh auth login`, then run `devaudit doctor` again.',
  },
  jq: {
    title: 'jq is missing',
    why: 'The generated CI scripts and the doctor use `jq` to read JSON.',
    guidance: 'Install jq (for example `brew install jq` or `apt install jq`) and run `devaudit doctor` again.',
  },
  curl: {
    title: 'curl is missing',
    why: 'The generated CI scripts and the post-deploy probe use `curl`.',
    guidance: 'Install curl and make sure it is on your PATH, then run `devaudit doctor` again.',
  },
  semgrep: {
    title: 'Semgrep is not installed on this machine',
    why: 'Local pre-commit security scans use Semgrep. CI installs its own copy, so only local scans are affected.',
    guidance: 'Install Semgrep (`pip install semgrep`) if you want the local scan; CI is not affected either way.',
  },

  // ---- release close-out ----
  releases: {
    title: 'A released release is still pending in the repository',
    why: "The portal says this release is released, but its ticket is still in `compliance/pending-releases/`, so the repository's records and the portal disagree.",
    guidance: 'Run `./scripts/close-out-release.sh <REQ>` for each release listed, or re-run the close-out workflow.',
  },

  // ---- onboarding checklist ----
  srs: {
    title: 'There is no software requirements specification',
    why: '`docs/SRS.md` is what changes are checked against for requirement drift, and nothing in the framework writes it for you.',
    guidance: 'Create `docs/SRS.md`; the `requirements-aligner` skill can bootstrap it from your code.',
  },
  rtm: {
    title: 'The requirements traceability matrix has no requirements',
    why: '`compliance/RTM.md` links each requirement to its tests and evidence; with no requirement row nothing can be traced.',
    guidance: 'Plan your first requirement (the `sdlc-implementer` skill adds its row to `compliance/RTM.md`).',
  },
  'e2e-regression': {
    title: 'The end-to-end regression setting and the Playwright config disagree',
    why: '`e2e_regression_enabled` and the Playwright `critical` and `regression` projects both declare whether the regression tiers exist; when they disagree the release gate runs the wrong thing, or nothing.',
    guidance: 'Make them agree: add the missing Playwright projects, or use `devaudit update --enable-e2e-regression` or `--disable-e2e-regression`.',
  },
  secrets: {
    title: 'A required GitHub secret is missing (or no longer used)',
    why: 'CI needs these repository secrets to upload evidence and to deploy; without them the workflows fail or skip.',
    guidance: 'Set each missing secret with `devaudit configure secret <NAME>`; `gh secret delete <NAME>` removes one that is no longer used.',
  },
  'pre-push-hook': {
    title: 'There is no pre-push hook',
    why: 'The pre-push hook is what enforces the `sdlc-implementer` rule before code leaves your machine.',
    guidance: 'Run `devaudit update` (it installs the hook), or add `.husky/pre-push` yourself.',
  },
  'reconcile-cli': {
    title: "The host's recovery command is not installed",
    why: "The webhook-loss recovery workflow needs the host's own command line on the runner; without it a missed deployment cannot be recovered automatically.",
    guidance: 'Install the command the check names, or accept that recovering a missed deployment is manual.',
  },
  'sync-conflicts': {
    title: 'A local edit is blocking a template update',
    why: 'A DevAudit-managed file was edited locally, so `devaudit update` left it alone and saved the new version beside it; until you resolve it the file is not on the current template.',
    guidance: 'Follow docs/sync-conflict-review.md for each file listed: keep your edit, take the new version, or merge.',
  },
  'patch-conflicts': {
    title: 'A local patch no longer applies',
    why: 'A patch in `.devaudit-patches/` could not be applied by the last `devaudit update`, so that file carries the unpatched upstream template.',
    guidance: 'Re-roll the patch against the current template, or remove it (docs/consuming-projects.md explains how).',
  },
  'accepted-exceptions': {
    title: 'An accepted exception needs review',
    why: 'An accepted end-to-end failure, accepted dependency risk or accepted vulnerability has no review date, a passed one, or expires soon; the CI gate fails on it again once it expires.',
    guidance: 'Review each exception listed: fix the cause, or renew it with a new `Review by:` date and a reason.',
  },
  'commitlint-config-shadowing': {
    title: 'An old commitlint config is hiding the managed one',
    why: "commitlint loads a legacy config before the managed `commitlint.config.mjs`, which silently disables the managed config's exemption for the sdlc-implementer sentinel.",
    guidance: 'Remove or merge the legacy commitlint config the check names, so the managed `commitlint.config.mjs` is the one loaded.',
  },
  'deploy-host': {
    title: 'The recorded deploy host does not match where production deploys',
    why: "`host` in `sdlc-config.json` decides which host-specific workflows and checks are generated; a wrong host gives you another provider's workflows.",
    guidance: 'Run `devaudit configure set host <host>` with the host the check names, then `devaudit update`.',
  },
  'production-url': {
    title: 'The production URL is not set up for the post-deploy probe',
    why: 'The post-deploy probe and smoke checks need the production URL secret, and a header when the production site is access-gated; without them the probe fails.',
    guidance: 'Set the secret the check names with `devaudit configure secret <NAME>` (and `DEVAUDIT_PROBE_HEADER` for a gated site).',
  },
  'custom-deploy': {
    title: 'The custom deploy settings are incomplete',
    why: 'With the `custom` host, `deploy-custom.yml` runs your `deploy_command` and needs its secrets; a missing piece makes the deploy fail or go unverified.',
    guidance: 'Set what the check names with `devaudit configure set <key> <value>` and `devaudit configure secret <NAME>`.',
  },
  'ci-runner': {
    title: 'The CI runner does not exist',
    why: 'Every workflow runs on the runner you configured; if no registered runner carries its label, the jobs queue forever.',
    guidance: 'Register a runner with that label, or change `runner` with `devaudit configure set runner <label>`.',
  },
  'e2e-release-gate': {
    title: 'The end-to-end release gate needs a look',
    why: 'The release gate decides which end-to-end tier must pass before a release can merge; the check found a setting that does not take effect, is invalid, or is too slow to be a gate.',
    guidance: 'Review the finding, then change the gate with `devaudit configure set release_gate_tier <none|smoke|critical|full>`.',
  },
  'test-tiers': {
    title: 'A test tier has no tests, or a requirement is not covered',
    why: 'A declared smoke, critical or full tier that finds no tests gates nothing, and an acceptance criterion with no test is not evidenced.',
    guidance: 'Add the missing tests (the `e2e-test-engineer` skill writes them) or fix the tier command with `devaudit configure set`.',
  },
  'pat-env': {
    title: 'Your personal access token is in an environment variable',
    why: 'Every process started from this shell, including AI agent sessions, inherits `DEVAUDIT_USER_TOKEN`, and an agent must never use your personal access token.',
    guidance: 'Run `devaudit auth login` (it keeps the token out of your shell environment) and unset `DEVAUDIT_USER_TOKEN`.',
  },
  credentials: {
    title: 'A DevAudit credential is in the wrong place or missing',
    why: 'The uploader key is for CI only, your viewer key is for reading the portal, and your personal access token stays out of files and environments; a key in the wrong place can leak or be misused.',
    guidance: 'Follow docs/credentials.md for the key the check names (`devaudit auth login`, `devaudit auth viewer-key set`).',
  },
  'agent-permissions': {
    title: 'The recommended agent protection rules are not all in place',
    why: 'Deny rules in your agent settings keep an AI session away from your personal access token and credential files.',
    guidance: 'Add the rules from docs/agent-permissions.md to your agent settings (a command that applies them arrives with the guided onboarding).',
  },

  // ---- release deferral ----
  'release-pr-closed': {
    title: 'A release PR was closed without releasing',
    why: 'The release pull request is closed unmerged but its portal release is still open and its ticket does not say it is deferred, so the ticket, the portal and `develop` disagree.',
    guidance: 'Decide in the portal and the ticket: defer the release, abandon it, or reopen the pull request.',
  },
  'deferred-will-ship': {
    title: 'A deferred requirement will ship unapproved',
    why: "A deferred requirement's commits are on `develop` and no pending release lists them as absorbed, so they will ship in the next release without an approval of their own.",
    guidance: "List the requirement under the shipping release's 'Absorbed predecessor releases', or revert its commits.",
  },
  'predecessors-none': {
    title: "A release says it absorbs nothing, but another release's commits are on develop",
    why: "The ticket says 'Absorbed predecessor releases: None' while another pending requirement has commits in the same range, so that requirement would ship without its own approval.",
    guidance: 'Add the other requirement to the ticket as an absorbed predecessor, or exclude its commits from the release.',
  },
  'bundle-members': {
    title: 'A bundled release member is out of step with its core',
    why: 'A co-tracked member of a declared bundle is still pending after the core release was archived or released, or has an orphan draft release on the portal.',
    guidance: "Close out or remove the member's ticket, and delete the orphan draft release in the portal.",
  },
  'deferred-portal-sync': {
    title: 'A release is deferred in the ticket but not on the portal',
    why: "The ticket declares the release deferred but the portal release is still in draft or review, so the portal's view of the release is wrong.",
    guidance: 'Defer the release on the portal (`devaudit doctor --fix` does it for you with your confirmation).',
  },
  'deferred-ticket-sync': {
    title: 'A release is deferred on the portal but not in the ticket',
    why: 'The portal release is deferred but the pending ticket does not say so. That may be an accidental deferral, so the repair is a decision, not a default.',
    guidance: 'Record the deferral in the ticket, resume the release on the portal, or leave it as it is.',
  },
  'superseded-ticket-sync': {
    title: 'A release is superseded in the repository but not on the portal',
    why: "The repository moved the ticket to superseded-releases/ when the successor was closed out, but the portal release is still deferred or open. The portal supersedes at close-out only a predecessor that was already deferred, so the two disagree and the release still shows as open work.",
    guidance: 'A portal admin supersedes the release by hand (see Absorbed and deferred releases in the change workflows guide); doctor does not make that call for you.',
  },
  'deferral-age': {
    title: 'A deferral has been open too long',
    why: 'A release deferred longer than `deferral_max_age_days` (or past its review-by date) is probably forgotten work that is blocking nothing and shipping nothing.',
    guidance: 'Resume the release, extend the deferral with a new date, or abandon it.',
  },
  'preset-drift': {
    title: "The configuration no longer matches the project's preset",
    why: 'A preset is a set of settings chosen together. When one has been edited by hand the project no longer runs what its preset says it does, and the evidence and gaps described for that preset may not hold.',
    guidance: 'Set the differing keys back with `devaudit configure`, switch to the preset that fits with `devaudit configure`, or record the project as custom if the differences are deliberate.',
  },
  'standards-fit': {
    title: 'The standards you need do not fit your approval settings',
    why: 'SOC 2 and ISO 27001 look for a release to be approved by someone other than the person who created or submitted it. When that person approves their own release the matching clauses show as gaps in the evidence, and the standards on the portal may not match the ones in your configuration.',
    guidance: 'Choose an approval setting with a different approver (`devaudit configure`), keep the gap and prepare a compensating control, or correct the standards in sdlc-config.json or the portal.',
  },
  'approval-policy': {
    title: "The repository and the portal disagree about who may approve a release",
    why: "The repository's approval.mode and the project's approval policy on the portal decide who can approve a release. When they differ, either the author is blocked from a release the repository expects them to approve, or the portal does not enforce the different approver the repository expects.",
    guidance: "Change approval.mode with `devaudit configure`, or change the project's approval policy in the portal (it needs a project admin).",
  },
  'ci-values': {
    title: 'A secret or variable the workflows read is not visible to them',
    why: 'GitHub reads a `secrets.X` or `vars.X` that does not exist, or that exists only inside an environment, as an empty string and does not fail. The generated workflows read repository-level values only (no job sets `environment:`), so a configuration value such as an `e2e_env` entry that points at one starts the app without it, and the first symptom is a wait that times out far from the cause.',
    guidance: 'Define the named secret or variable at repository level (`gh secret set NAME` or `gh variable set NAME`, you are prompted for the value), or correct the name in `sdlc-config.json`. Write `${{ secrets.NAME || \'\' }}` for a value that may be empty.',
  },
  // DevAudit-Installer#1215, #1227
  'stage3-evidence': {
    title: 'A pending release is missing Stage 3 evidence its release PR needs',
    why: "The release PR's Compliance Validation fails while a Stage 3 operator sign-off is pending or the human UAT pack is missing, so the first sign of either would otherwise be a red release PR, after the evidence has been uploaded.",
    guidance: 'Resume the REQ with the sdlc-implementer skill: Phase 3 step 5d collects the sign-offs in one reply, and step 3c writes the UAT pack. `bash scripts/check-operator-signoffs.sh REQ-XXX` lists pending sign-offs; `devaudit configure set uat.human_pack <risk|always|never>` sets when the pack is required.',
  },
  'stage3-evidence:signoff-pending': {
    title: 'A Stage 3 sign-off is still pending',
    why: "An `## Operator sign-off` block in the REQ's evidence has an unanswered box or a missing reviewer or date. The block is the operator's attestation of the finished evidence; the release PR fails while it is pending.",
    guidance: 'Resume the REQ with the sdlc-implementer skill and reply `approved`, `updated and approved`, or the changes needed (Phase 3 step 5d); or tick the boxes that apply, mark one that does not apply `- [~]`, and fill Reviewer and Date.',
  },
  'stage3-evidence:uat-pack-missing': {
    title: 'The human UAT pack is missing',
    why: 'A UAT tester who does not know the system needs a briefing and a step-by-step procedure, and the completed execution record is ISO 29119-3 evidence. `uat.human_pack` requires the pack for this REQ, and the release PR fails without it.',
    guidance: 'Resume the REQ with the sdlc-implementer skill (Phase 3 step 3c writes the pack from its templates), or `devaudit configure set uat.human_pack never` if the project does not need one.',
  },
  'stage3-evidence:uat.human_pack': {
    title: 'uat.human_pack has a value DevAudit does not know',
    why: 'Only risk, always and never are understood; anything else is read as risk, so a hand edit meant to turn the pack off or on silently does neither.',
    guidance: 'Set it with `devaudit configure set uat.human_pack <risk|always|never>`.',
  },
  'stage3-evidence:uat.mode': {
    title: 'uat.mode has a value DevAudit does not know',
    why: 'Only manual and auto are understood; anything else is read as manual, so a hand edit meant to turn agent-executed UAT on does nothing.',
    guidance: 'Set it with `devaudit configure set uat.mode <manual|auto>`.',
  },
  'stage3-evidence:uat.mode-independence': {
    title: 'Agent-executed UAT with a solo approver has no independent reviewer',
    why: 'With uat.mode auto the agent executes the UAT procedure and a human reviews and signs off. With approval.mode solo_with_gap the reviewer is the author, so nobody independent of the change has looked at the result. The recorded control gap covers this; it does not remove it.',
    guidance: 'Ask a second person to review the UAT record, or accept the recorded gap (the control-gap risk entry and the solo sign-off on the release ticket), or set `devaudit configure set uat.mode manual`.',
  },
  'stage3-evidence:uat.mode-no-environment': {
    title: 'Agent-executed UAT with no UAT environment declared',
    why: 'With uat.mode auto the agent executes the UAT procedure on a deployed UAT environment. uat.enabled is how the project says it has one; while it is not true the agent has nowhere to run the steps.',
    guidance: 'Set `uat.enabled` and `uat.url` in sdlc-config.json once a UAT environment exists, or `devaudit configure set uat.mode manual` to have a tester run the procedure by hand.',
  },
  // DevAudit-Installer#1297
  // DevAudit-Installer#1335
  'ci-pipeline': {
    title: 'Something from before the single CI pipeline is left',
    why: 'Since DevAudit-Installer#1335 one workflow, ci.yml, reports the required check Quality Gates: a plan job decides what runs, the feature E2E and the release provenance are jobs of it, and two configuration keys were retired. A leftover from the earlier layout either does nothing or, for a kept workflow, reports a second Quality Gates check.',
    guidance: 'Follow the finding: delete the leftover workflow, remove the retired key, or change the Playwright guard. See docs/ci-pipeline.md, section "Upgrading from the earlier layout".',
  },
  'ci-pipeline:legacy-workflow': {
    title: 'A workflow the single CI pipeline replaced is still there',
    why: 'ci-status-fallback.yml, quality-gates-provenance.yml and feature-e2e.yml are no longer generated: ci.yml does their work. update removes an unmodified copy and keeps a modified one. A copy that is left reports a second check named Quality Gates, which can pass or fail independently of the real one.',
    guidance: 'Delete it on a fix branch (git rm .github/workflows/<file>) after reading the .devaudit-new note if update kept it as a conflict, and move any customisation into sdlc-config.json.',
  },
  'ci-pipeline:retired-key': {
    title: 'sdlc-config.json still has a retired key',
    why: 'paths_ignore_pull_request and reuse_pull_request_gates were retired: documentation-only changes always skip the gates, and a merge always reuses the result of a pull request run that tested the same tree. The keys have no effect any more; configure set refuses them.',
    guidance: 'Remove the key from sdlc-config.json.',
  },
  'ci-pipeline:feature-workflow-guard': {
    title: 'A Playwright config guards on the old feature workflow name',
    why: 'The feature E2E used to be its own workflow, Feature In-Scope E2E, and some configs left a project out of it by testing GITHUB_WORKFLOW. It is a job of ci.yml now, so GITHUB_WORKFLOW is CI Pipeline, the guard never matches, and the project it should skip (often a destructive regression project) runs in the feature E2E.',
    guidance: "Test process.env.GITHUB_JOB === 'feature-e2e' instead (or process.env.DEVAUDIT_E2E_SCOPE === 'feature').",
  },
  'pull-request-gates': {
    title: 'Documentation-only changes may still run the full quality gates',
    why: 'The plan job of ci.yml skips the gates for a pull request or a push that changes only paths_ignore paths (DevAudit-Installer#1335). A documentation path that paths_ignore leaves out makes such a change run the whole Quality Gates job, tens of minutes on a shared runner.',
    guidance: 'Add the documentation paths the finding names to paths_ignore with `devaudit configure set paths_ignore <the whole list>`, then `devaudit update` on a fix branch. A change to a workflow file always runs the gates.',
  },
  'pull-request-gates:docs-not-ignored': {
    title: 'paths_ignore leaves a documentation path out',
    why: 'A change under a documentation path that paths_ignore does not cover starts ci.yml on push, and on a pull request when docs-only skipping is on. A bare *.md pattern matches only the repository root in a GitHub path filter, so markdown in a folder needs **/*.md as well.',
    guidance: 'Add the patterns the finding names with `devaudit configure set paths_ignore <the whole list>` (it replaces the list), then run `devaudit update`.',
  },
  // DevAudit-Installer#1351
  'ci-cycle': {
    title: 'CI may take longer than it needs to',
    why: 'Feedback on a pull request should arrive in 10 to 15 minutes. A step that cannot fail the job, the same tests run twice, one Playwright worker, or one runner shared by many workflows each add minutes to every change, and the cost is paid on every pull request and merge.',
    guidance: 'Use the `ci-cycle-time` skill: it measures where the time goes (`scripts/ci-cycle-report.sh`), ranks the fixes by minutes saved and risk, and hands the chosen changes to `devaudit-configure` or `e2e-ci-reliability`.',
  },
  'ci-cycle:report-only-duplicates': {
    title: 'The report-only E2E step repeats tests the gate already ran',
    why: 'The report-only authenticated E2E step runs a project that the gating E2E step also runs, so those tests run twice on every pull request and merge, and the second run can never fail the job.',
    guidance: 'Limit it to the projects the gating step does not run with `devaudit configure set report_only_e2e_projects <projects>`, or remove the step with `devaudit configure set report_only_e2e_enabled false`.',
  },
  'ci-cycle:playwright-workers-1': {
    title: 'Playwright runs with one worker in CI',
    why: 'With `workers` set to 1 the suite runs one spec file at a time. On a runner with several cores the rest sit idle; a suite that is safe to run in parallel finishes in a fraction of the time.',
    guidance: 'Raise it one step at a time (2, then 4), running the tier twice at each step; the `e2e-ci-reliability` skill (references/worker-counts.md) covers suites that share a database.',
  },
  'ci-cycle:report-only-share': {
    title: 'A report-only step is a large share of the gating job',
    why: 'A step that cannot fail the job still holds the runner for its whole duration, on every pull request and merge. When it is over a quarter of the job it is the biggest single cost of the gate, for information only.',
    guidance: 'Decide whether it earns its time: remove it, move it to a nightly run with an owner, or promote it to a gate. The `ci-cycle-time` skill estimates the minutes each choice saves.',
  },
  'ci-cycle:report-only-unreviewed': {
    title: 'The report-only step keeps failing and nothing happens',
    why: 'The step failed in several recent runs while the job passed. A failure that blocks nothing and that nobody reads costs the time of the step and protects nothing; defects it finds reach the integration branch unseen.',
    guidance: 'Give its failures an owner and a deadline, or promote it to a gate once stable, or remove it with `devaudit configure set report_only_e2e_enabled false`.',
  },
  'ci-cycle:single-runner': {
    title: 'One runner serves many workflows',
    why: 'A self-hosted runner runs one job at a time. When many workflows use its label, a long regression, deploy or nightly run makes the next pull request gate wait in the queue, sometimes longer than the gate itself takes.',
    guidance: 'Register a second runner with the label, give heavy workflows their own label, or move the nightly run to a quiet hour with `devaudit configure set scheduled_full_regression`.',
  },
  'ci-cycle:setup-runner-wait': {
    title: 'Jobs wait in "Set up runner" while nothing else of this repository runs',
    why: 'Several repositories can share one self-hosted runner host, and the host\'s job-started hook takes a host-wide lock, so a job of one repository can wait there for the jobs of the others. The wait shows as time in "Set up runner" before the first real step, not as queue time, and adding runners for this repository does not shorten it.',
    guidance: 'The lock is a runner-host change tracked outside DevAudit (docs/self-hosted-runner-ci.md, "Job isolation"). Meanwhile the `ci-cycle-time` skill can list which light jobs (status fallback, evidence upload, release registration) could run on a GitHub-hosted runner so they stop competing for it.',
  },
  // DevAudit-Installer#1365
  'portal-address': {
    title: 'No DevAudit server address is configured',
    why: 'From 2.0 the CI subscription check asks your DevAudit server whether the organisation has an active subscription. It finds the server in devaudit.base_url in sdlc-config.json, or the DEVAUDIT_BASE_URL secret, or the older repository variable of that name. With none of them, Quality Gates fails with "No DevAudit base URL".',
    guidance: 'Run `devaudit doctor --fix` (it asks first), or `devaudit configure set devaudit.base_url https://devaudit.ai`; use your own server\'s address if you run one.',
  },
  'portal-address:no-portal-address': {
    title: 'devaudit.base_url is not set and no DEVAUDIT_BASE_URL secret or variable exists',
    why: 'The CI subscription check of the plan job has no address to ask, so it fails the run before any gate starts.',
    guidance: 'Set it with `devaudit configure set devaudit.base_url https://devaudit.ai` (or `doctor --fix`), no `devaudit update` is needed because the workflows read it at run time.',
  },
  // DevAudit-Installer#1357
  'release-secrets': {
    title: 'The release publish token is missing',
    why: 'The installer\'s release workflow publishes to the DevAudit registry with DEVAUDIT_PUBLISH_TOKEN. Without it a release stops at its first publish step.',
    guidance: 'Ask the portal operator for the value (the portal\'s PACKAGE_PUBLISH_TOKEN) and run `gh secret set DEVAUDIT_PUBLISH_TOKEN`.',
  },
  'release-secrets:publish-token-missing': {
    title: 'The release publish token is not set',
    why: 'DEVAUDIT_PUBLISH_TOKEN is the bearer token of the portal\'s publish routes. Its value is the portal\'s PACKAGE_PUBLISH_TOKEN, which only the portal operator holds, so it cannot be issued from here.',
    guidance: 'Ask the portal operator for the value and run `gh secret set DEVAUDIT_PUBLISH_TOKEN` (you are prompted for it).',
  },
  // DevAudit-Installer#1346
  subscription: {
    title: 'The DevAudit subscription is not active, or could not be checked',
    why: 'DevAudit is subscription-only: while the organisation has no active paid plan (a trial counts), CI fails its subscription check and the portal refuses uploads, releases and new projects. The portal alone decides; this check reports what it says.',
    guidance: 'Resubscribe at https://devaudit.ai/orgs (an organisation owner can), or sign in again with `devaudit auth login` if the token was rejected.',
  },
  'subscription:not-entitled': {
    title: 'The organisation has no active DevAudit subscription',
    why: 'The portal reports the organisation as not entitled (lapsed, cancelled or on the Free plan), so CI fails its subscription check and the portal refuses writes. Evidence already uploaded stays readable and exportable.',
    guidance: 'An organisation owner resubscribes at https://devaudit.ai/orgs; run `devaudit doctor` again afterwards.',
  },
  'subscription:token-invalid': {
    title: 'Your DevAudit token was rejected',
    why: 'The subscription check needs your signed-in token, and the portal answered 401: it is invalid, expired or revoked.',
    guidance: 'Run `devaudit auth login` and paste a new personal access token.',
  },
  'subscription:portal-unsupported': {
    title: 'This portal does not support subscriptions yet',
    why: 'The portal answered 404 for the entitlement endpoint the CLI and CI call, so it is older than this CLI expects.',
    guidance: 'Update the portal, or contact DevAudit support.',
  },
  'subscription:refused': {
    title: 'The portal refused the subscription check',
    why: 'The portal answered with an error other than a bad token, usually because your account is not a member of the project\'s organisation.',
    guidance: 'Check that your account belongs to the project\'s organisation, then run `devaudit doctor` again.',
  },
  'subscription:unreachable': {
    title: 'The portal did not answer the subscription check',
    why: 'The portal was unreachable or answered with a server error, so the subscription was not checked. An outage on the portal side never fails CI.',
    guidance: 'Run `devaudit doctor` again later.',
  },
  // DevAudit-Installer#1265
  'cli-version': {
    title: 'The devaudit CLI or this project\'s last sync is behind the latest published version',
    why: 'Templates, scripts, skills and generated workflows come from the CLI that runs `update`. A stale global install passes every other check and quietly syncs outdated files, so the project drifts from what the framework now ships.',
    guidance: 'Run `npx @metasession.co/devaudit-cli@latest update` on a fix branch (it runs the latest without installing it), or `npm install -g @metasession.co/devaudit-cli@latest` first. Set `DEVAUDIT_SKIP_VERSION_CHECK=1` to turn the registry read off.',
  },
  'cli-version:installed-cli': {
    title: 'This devaudit CLI is older than the latest published one',
    why: '`devaudit update` copies the templates it ships. An older CLI copies older templates over the project, and nothing else reports it.',
    guidance: 'Use the latest without installing it: `npx @metasession.co/devaudit-cli@latest update`. Or upgrade the global install: `npm install -g @metasession.co/devaudit-cli@latest`.',
  },
  'cli-version:synced-version': {
    title: 'The templates in this project were synced by an older version',
    why: '`devaudit_synced_version` in sdlc-config.json records the CLI that last ran `update`. A newer one is published, so the project does not have its fixes.',
    guidance: 'Run `devaudit update` (from the latest CLI) on a fix branch and review the diff.',
  },
  // DevAudit-Installer#1272
  'delivery-workflow': {
    title: 'A DevAudit Delivery run would stop before the agent starts',
    why: "`delivery.enabled` says this repository accepts delivery runs: the portal dispatches `devaudit-delivery`, and the generated workflow starts a headless agent session. On the repository side the run stops at once when the workflow or its prompt file is missing or either repository secret it reads is not set, and the workflow must install the Claude Code version this CLI generates, so a stale pin runs an unreviewed version. On the portal side (#1321, read with your viewer key) the portal refuses to start a run when the DevAudit Agent GitHub App is not set up or not installed on the repository, when the project has no live delivery-agent key, or when the workflow is not on the default branch.",
    guidance: 'Run `devaudit update` on a fix branch to regenerate the workflow and the prompt, and merge it so it reaches the default branch (a repository_dispatch runs the workflow from there). `devaudit install --delivery` issues the delivery-agent portal key and stores both secrets; `gh secret set DEVAUDIT_AGENT_API_KEY` stores the agent session key. A portal finding carries its own fix (for example the App install link).',
  },
  'delivery-workflow:workflow-missing': {
    title: 'The delivery workflow is missing',
    why: 'The portal starts a delivery run with a repository_dispatch event; without .github/workflows/devaudit-delivery.yml on the default branch nothing receives it and the run never starts.',
    guidance: 'Run `devaudit update` on a fix branch, then merge it into the integration branch and release it so the file reaches the default branch.',
  },
  'delivery-workflow:claude-code-version': {
    title: 'The delivery workflow installs a different Claude Code version',
    why: 'The generated workflow pins the Claude Code CLI so a delivery run is repeatable and a new version is adopted on purpose. A different pin means the file was edited by hand or generated by another CLI version.',
    guidance: 'Run `devaudit update` on a fix branch to regenerate the workflow with the version this CLI pins.',
  },
  'delivery-workflow:prompt-missing': {
    title: 'The delivery prompt file is missing',
    why: 'The workflow reads the headless session prompt from .devaudit/delivery-prompt.md; without it the agent step fails before the session starts.',
    guidance: 'Run `devaudit update` on a fix branch to regenerate it.',
  },
  'delivery-workflow:token-source': {
    title: 'It is not set where the delivery agent gets its GitHub token',
    why: "A push or pull request made with the workflow's own token starts no other workflow, so the release's checks never run and the run stalls holding its quota. The agent needs a token of its own: a machine user's fine-grained token in a repository secret (pilot), or a short-lived one the portal mints from the DevAudit Agent GitHub App installed on the repository (product). `delivery.github_token_source` records which.",
    guidance: 'Run `devaudit configure set delivery.github_token_source app` and install the DevAudit Agent GitHub App on the repository, or `devaudit configure set delivery.github_token_source secret` and set the repository secret DEVAUDIT_AGENT_GITHUB_TOKEN.',
  },
  'delivery-workflow:token-secret-missing': {
    title: "The delivery agent's GitHub token secret is not set",
    why: 'The repository chose its own token for the agent (delivery.github_token_source: secret) but DEVAUDIT_AGENT_GITHUB_TOKEN does not exist. The workflow then asks the portal for an App token instead, which fails when the App is not installed, so the run stops before the agent starts.',
    guidance: "Set it with `gh secret set DEVAUDIT_AGENT_GITHUB_TOKEN` (a machine user's fine-grained token with Contents and Pull requests read/write and Issues read on this repository), or switch to the portal's App with `devaudit configure set delivery.github_token_source app`.",
  },
  'delivery-workflow:workflow-token-stale': {
    title: "The delivery workflow does not resolve the agent's GitHub token the current way",
    why: "A workflow generated before the token handling changed falls back to the default token, with which a push starts no CI, or never asks for a token at all. The run would then open a release whose checks never run.",
    guidance: 'Run `devaudit update` on a fix branch to regenerate the workflow, and merge it so it reaches the default branch.',
  },
  'delivery-workflow:secret-missing': {
    title: 'A repository secret a delivery run reads is not set',
    why: 'The first step of a delivery run checks DEVAUDIT_AGENT_API_KEY (what the headless session authenticates with) and DEVAUDIT_AGENT_PORTAL_KEY (the delivery-agent portal key, which makes the agent the creator of the release); with either missing the run fails at once.',
    guidance: 'Run `devaudit install --delivery` with DEVAUDIT_AGENT_API_KEY in the environment: it issues the delivery-agent portal key and stores both secrets. Or `gh secret set <NAME>` for the one that is missing.',
  },
  // DevAudit-Installer#1321: the portal side of Delivery, read from GET /api/ci/delivery-readiness.
  'delivery-workflow:portal-app-not-installed': {
    title: 'The DevAudit Agent GitHub App is not installed on this repository',
    why: 'The portal uses its installation on the repository for every delivery run, whatever `delivery.github_token_source` says: it checks through it that the delivery workflow is on the default branch, and with `app` it also mints the agent token from it. Without the installation the portal refuses the run before it starts.',
    guidance: 'Install the App on this repository with the link in the finding (a GitHub organisation owner may have to approve it), then run `devaudit doctor` again.',
  },
  'delivery-workflow:portal-app-not-configured': {
    title: 'The portal has no DevAudit Agent GitHub App configured',
    why: 'The portal needs its DevAudit Agent GitHub App for every delivery run, whatever `delivery.github_token_source` says: it checks through it that the workflow is on the default branch. None is configured on this portal, so every run is refused. Registering the App is operator work on the portal and is never done from a repository.',
    guidance: 'Ask the portal operator to register the App. Nothing in this repository fixes it, and switching the token source does not help.',
  },
  'delivery-workflow:portal-no-agent-key': {
    title: 'The project has no live delivery-agent key',
    why: 'A delivery run registers its release and reports its progress with the delivery-agent key, so the portal refuses to start a run while the project has none, or only a revoked or expired one.',
    guidance: 'Run `devaudit install --delivery`: it issues a new delivery-agent key and stores it as the repository secret DEVAUDIT_AGENT_PORTAL_KEY.',
  },
  'delivery-workflow:portal-workflow-missing': {
    title: 'The delivery workflow is not on the default branch',
    why: 'A repository_dispatch runs the workflow from the default branch only. A copy on an unmerged fix branch passes the file check here and still starts nothing.',
    guidance: 'Merge the branch that adds .github/workflows/devaudit-delivery.yml into the default branch (release it, under GitFlow).',
  },
  'delivery-workflow:portal-repository-unsupported': {
    title: 'The project repository is not one Delivery can use',
    why: 'Delivery runs only against a GitHub repository recorded on the project. The portal cannot dispatch to any other.',
    guidance: 'Set the project repository (a github.com URL) on the portal.',
  },
  'delivery-workflow:portal-check-failed': {
    title: 'The portal could not finish checking Delivery readiness',
    why: "One of the portal's own checks (for example the call to GitHub) failed, so it could not say whether a run would start.",
    guidance: 'Run `devaudit doctor` again in a few minutes.',
  },
  'delivery-workflow:portal-unknown': {
    title: 'The portal reports a Delivery problem this CLI does not know',
    why: "The portal is newer than this CLI and named a problem code it has no text for; the portal's message is shown as is.",
    guidance: "Follow the portal's message, and update the CLI.",
  },
  'test-data': {
    title: 'The test data is not fully declared',
    why: 'Tests that write data need a place to write it that cannot hurt anyone, a way to put it back, and a seed the tests can rely on. When any of that is missing or contradictory, a run can collide with people, leave data behind, or pass while hiding tests that skipped for lack of data.',
    guidance: 'Run `devaudit configure` to answer where the tests get their data, and use the `e2e-test-data` skill to create the seed, reset and checks.',
  },
  'test-data:isolation-unset': {
    title: 'The regression has no declared place for its data',
    why: 'The regression is enabled, but nothing says where its tests get their data (a fresh database, a shared environment, or none). Without that answer DevAudit cannot tell whether a run can collide with people or leave data behind.',
    guidance: 'Run `devaudit configure` (it asks), then use the `e2e-test-data` skill to create the seed and reset scripts.',
  },
  'test-data:shared-writes': {
    title: 'The regression writes to an environment other people use',
    why: 'With shared data, a run can collide with a person using the environment, and a run killed part-way leaves data dirty for the next one. It is recorded as a risk, not blocked.',
    guidance: 'Give the regression its own data (`e2e_data_isolation: ephemeral`), serialise its runs (`shared_serialised`), or leave it as it is and accept the risk.',
  },
  'test-data:shared-unattended': {
    title: 'An unattended regression runs against shared data',
    why: 'The full regression runs on a schedule or after every deploy with nobody watching, against data that is shared. A person using that environment at that time collides with the run, and a killed run leaves data dirty until someone resets it.',
    guidance: 'Change the isolation, turn the unattended run off, or leave it as it is; the `e2e-test-data` skill helps design an isolated seed.',
  },
  'test-data:seed-path-missing': {
    title: 'A declared seed path or script does not exist',
    why: 'The configuration names seed files or scripts that are not in the repository, so the seed step and the drift check cannot work.',
    guidance: 'Use the `e2e-test-data` skill to create the seed, or correct the paths with `devaudit configure set e2e_seed_paths <paths>`.',
  },
  'test-data:seed-paths-empty': {
    title: 'The seed command is set but its files are not listed',
    why: 'DevAudit hashes the files in `e2e_seed_paths` to tell when the seed changed; with none listed it cannot, and a changed seed goes unnoticed.',
    guidance: 'List the seed files or folders with `devaudit configure set e2e_seed_paths <paths>`.',
  },
  'test-data:serialised-no-group': {
    title: 'Runs against the shared environment are not serialised',
    why: 'The data is declared shared but only used by the tests, one run at a time, yet no concurrency group makes runs queue, so two runs can overlap.',
    guidance: 'Set `e2e_concurrency_group` with `devaudit configure set e2e_concurrency_group <name>`.',
  },
  'test-data:fixture-not-seeded': {
    title: 'Specs may refer to seed data that is not in the seed',
    why: 'This is a text heuristic and can be wrong: specs mention fixture names that do not appear in the seed files, which often means a test that skips or fails for lack of data.',
    guidance: 'Use the `e2e-test-data` skill to compare the seed with the specs (its drift check).',
  },
  'test-data:feature-destructive': {
    title: 'Feature runs include a project that changes shared data',
    why: 'Every feature pull request runs all Playwright projects, including `regression`, against a backend other people use, which can change or delete their data.',
    guidance: 'Limit the feature run with `devaudit configure set feature_e2e_projects smoke,critical`.',
  },
  'test-data:seed-changed-since-last-run': {
    title: 'The seed changed since the last regression ran',
    why: 'The last regression ran against an older seed, so its result does not tell you how the current seed behaves. This is advisory.',
    guidance: 'Review the seed change with the `e2e-test-data` skill and run the regression again.',
  },
  durations: {
    title: 'The run times of your CI jobs could not be measured',
    why: 'How long the smoke, critical and full test groups take decides which release gate is practical; the doctor measures them from your recent successful runs.',
    guidance: 'Install and sign in to the GitHub CLI (`gh auth login`); once the workflows have run successfully the times appear here.',
  },
};

/** Checks that are re-run after a fix because they read what the fixed check read (a dependent runs after the check it depends on). */
export const CHECK_DEPENDENTS: Readonly<Record<string, readonly string[]>> = {
  'test-tiers': ['test-data'],
  'preset-drift': ['test-data'],
};

/** Every check name doctor can emit that has an explanation. */
export const EXPLAINED_CHECKS: readonly string[] = Object.keys(CHECK_EXPLANATIONS);

/** The explanation for a check, or undefined for a name this table does not know. */
export function explanationFor(check: string): GapExplanation | undefined {
  return CHECK_EXPLANATIONS[check];
}

/**
 * The gaps behind one check result: one per finding when it lists findings, even when the check as a
 * whole is ok (an informational check such as `agent-permissions` reports a repair without failing);
 * otherwise one for the check as a whole when it is not ok; otherwise none.
 */
export function gapsFromCheck(check: CheckResult): Gap[] {
  const explanation = explanationFor(check.name);
  if (check.findings && check.findings.length > 0) {
    return check.findings.map((finding) => {
      // A finding may carry its own explanation, keyed `<check>:<subject>` (the test-data findings do).
      // A per-REQ subject (`REQ-120: signoff-pending`) is looked up without its REQ prefix (#1227).
      const bare = /^REQ-[A-Za-z0-9-]+: /.test(finding.subject) ? finding.subject.slice(finding.subject.indexOf(': ') + 2) : finding.subject;
      const gap = findingToGap(
        check.name,
        finding,
        CHECK_EXPLANATIONS[`${check.name}:${finding.subject}`] ?? CHECK_EXPLANATIONS[`${check.name}:${bare}`] ?? explanation,
      );
      if (!finding.alternatives || finding.alternatives.length === 0) return gap;
      const extra = finding.alternatives.map((alt) => findingToGap(check.name, { ...finding, remediation: alt }, explanation).options[0]!);
      return { ...gap, options: [...gap.options, ...extra] };
    });
  }
  if (check.ok) return [];
  return [findingToGap(check.name, { subject: check.name, detail: check.detail }, explanation)];
}

export function gapsFromChecks(checks: readonly CheckResult[]): Gap[] {
  return checks.flatMap(gapsFromCheck);
}

/**
 * The gaps of the close-out check: one per release that is released on the portal but still pending
 * locally (each with its repair), otherwise the check as a whole.
 */
export function gapsFromCloseout(closeout: CheckResult, drifted: readonly Finding[]): Gap[] {
  if (closeout.ok) return [];
  if (drifted.length === 0) return gapsFromCheck(closeout);
  const explanation = explanationFor(closeout.name);
  return drifted.map((finding) => findingToGap(closeout.name, finding, explanation));
}
