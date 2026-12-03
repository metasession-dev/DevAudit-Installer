# What you get with DevAudit

This page explains, without jargon, what DevAudit adds to your software project. Prices are at [devaudit.ai/pricing](https://devaudit.ai/pricing).

## In one paragraph

Every change to your software follows the same short process: it is planned, built, tested, reviewed by a person, and checked again after it goes live. Each step leaves a record. DevAudit collects those records in one place, the evidence portal, and shows which clauses of SOC 2, ISO 27001, ISO/IEC/IEEE 29119, GDPR and the EU AI Act they support. When an auditor or a customer asks how you build software, you show them the portal instead of putting a folder together by hand.

DevAudit measures **evidence readiness, not compliance**. It never says a project is "compliant" or "certified". An auditor decides what the evidence means.

## The process (the SDLC)

DevAudit installs a delivery process into your repository. Every change that users will notice goes through five stages:

| Stage | What happens | What it leaves behind |
| --- | --- | --- |
| 1. Plan | The change gets a requirement number (for example `REQ-042`), a risk assessment and a test plan. | The requirement, the risk entry and the test plan |
| 2. Build and test | The change is built on its own branch. Automated checks run on every pull request. | Test results and security scan reports |
| 3. Compile evidence | The records for the change are gathered and a person checks the change works as intended (user acceptance testing, UAT). | The evidence pack for the release |
| 4. Review | A pull request asks for release. It cannot be merged until the release is approved in the portal. | The approval: who approved, and when |
| 5. Go live | After the merge, production is checked automatically and the result is recorded. | The production check, and an incident record if it fails |

Small changes that users will not notice, such as documentation or tooling, take a lighter path. They still need passing checks and a person's review, but they do not become a release of their own. See [`change-workflows.md`](./change-workflows.md).

The process works with Claude Code, Cursor, Windsurf, Gemini CLI, Codex, Copilot and other AI coding agents. The agent follows the same stages a person would and stops whenever a person has to decide or approve.

## The compliance gates

A gate is an automated check that must pass before a change moves on. DevAudit sets these up in your GitHub repository:

- **Quality gates on every pull request:** type checks, a security scan of the code, a check of your dependencies for known vulnerabilities, automated browser tests and a build. A pull request cannot merge while they fail.
- **Release checks:** the release contains only what it claims to contain, its evidence is complete, and its commits name their requirement.
- **Approval gate:** a release cannot reach production until it is approved in the portal. You choose whether the author may approve their own release (recorded as a gap in the evidence) or whether someone else must.
- **Production check:** a short test against the live system after each release. A failure opens an incident.
- **Scheduled reviews:** a full test run at night, if you choose it, and a periodic review every quarter.

[`compliance-gates.md`](./compliance-gates.md) lists the workflow that runs each gate.

## The evidence

For each release the portal holds:

- the plan: the requirement, the risk assessment and the test plan;
- what ran: test results, security scan reports, screenshots and production checks, uploaded by the gates themselves rather than by hand;
- who decided: who approved the release, any risks accepted, and any test failure accepted with its reason;
- how it fits together: which releases, changes and evidence belong together, so one release can be traced from its plan to production.

Documents that change over time, such as the requirements, architecture decisions and the risk register, stay in your repository where you can review them. Large or machine-made files go to the portal. See [`evidence-tiers.md`](./evidence-tiers.md).

The portal maps the evidence to clauses of each standard. The mapping is public data that anyone can read ([`framework-registry.md`](./framework-registry.md)). A clause that cannot be checked from your records is shown as "unknown", never as "missing".

## Setting it up

You choose how much process you want from four presets, from a solo developer who approves their own releases to a team where a separate person approves every release and the full test pack must pass ([`presets.md`](./presets.md)). Install it with one command ([`onboarding.md`](./onboarding.md)). `devaudit doctor` then tells you what is set up, what is missing, and how to fix it.

Starter documents for GDPR records of processing, data protection impact assessments, AI disclosure, incident reports and periodic reviews are available when you need them ([`governance-templates.md`](./governance-templates.md)).

## Who does the work

There are two ways to work:

- **Your own team runs it.** Your developers, or your own AI agents, follow the process, and DevAudit records the evidence.
- **Metasession does the work for you.** Metasession engineers build each change with Claude Code in their own sessions, in your GitHub repository, in weekly sprints. Your lane sets how many points a sprint holds: Starter 1, Growth 2, Scale 4. Work is sized in points by one published rule ([devaudit.ai/how-we-size](https://devaudit.ai/how-we-size)): 1 point is up to 3 acceptance criteria in one area, 2 points is 4 to 6, and anything bigger is split.

Either way, every release goes to UAT first. A person in your organisation tests it and approves it in DevAudit before it goes to production. Neither the AI nor Metasession's engineers can approve a customer's release. The evidence is the same in both cases.

Projects start with a free 30-minute introduction, booked at [devaudit.ai/start](https://devaudit.ai/start) after a short brief that AI reviews.

## What DevAudit does not do

- It does not make a project compliant by being installed. It helps you apply controls consistently and show that you did.
- It does not replace an auditor, a lawyer or your own judgement about risk.
- It does not reproduce the text of any standard.
