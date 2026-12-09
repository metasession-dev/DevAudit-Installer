import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { describe, expect, it } from 'vitest';
import type { Entitlement } from '../src/lib/devaudit-api.js';

/**
 * DevAudit-Installer#1392: contracts/entitlement.schema.json is the one description of the answer of
 * GET /api/entitlement. The portal validates its route output against its copy; here the CLI's type, the CI script and
 * the schema's own examples must agree with it, so a field changed on one side fails a test on the other.
 */
const require = createRequire(import.meta.url);
const ROOT = resolve(__dirname, '..', '..');
const SCHEMA = JSON.parse(readFileSync(join(ROOT, 'contracts', 'entitlement.schema.json'), 'utf-8')) as {
  properties: Record<string, unknown>;
  examples: Array<Record<string, unknown>>;
};

function validator(): (v: unknown) => boolean {
  const Ajv = require('ajv');
  const ajv = new (Ajv.default ?? Ajv)({ allErrors: true, strict: false });
  return ajv.compile(SCHEMA);
}

describe('contracts/entitlement.schema.json', () => {
  const validate = validator();

  it('accepts its own examples', () => {
    for (const example of SCHEMA.examples) expect(validate(example)).toBe(true);
  });

  it('rejects an answer without a boolean entitled', () => {
    expect(validate({})).toBe(false);
    expect(validate({ entitled: 'true', organisationSlug: 'a', planId: 'p' })).toBe(false);
  });

  it('requires the plan and the organisation when entitled is true, because CI prints them', () => {
    expect(validate({ entitled: true })).toBe(false);
    expect(validate({ entitled: true, planId: 'team' })).toBe(false);
    expect(validate({ entitled: false })).toBe(true);
  });

  it('rejects a trial end that is not a timestamp, and accepts null', () => {
    expect(validate({ entitled: true, organisationSlug: 'a', planId: 'p', trialEndsAt: 'soon' })).toBe(false);
    expect(validate({ entitled: true, organisationSlug: 'a', planId: 'p', trialEndsAt: null })).toBe(true);
  });

  it('lists every field of the CLI Entitlement type', () => {
    const sample: Required<Entitlement> = {
      organisationId: 'o', organisationSlug: 's', planId: 'p', entitled: true, trialEndsAt: null, message: 'm',
    };
    for (const key of Object.keys(sample)) expect(Object.keys(SCHEMA.properties)).toContain(key);
  });
});

describe('check-entitlement.sh against the schema examples', () => {
  function run(body: unknown): { code: number; out: string } {
    const dir = mkdtempSync(join(tmpdir(), 'entitlement-'));
    writeFileSync(join(dir, 'body.json'), JSON.stringify(body));
    // A stand-in curl: write the body to the file named by -o and print the status code, as the script expects.
    const stub = join(dir, 'curl');
    writeFileSync(stub, '#!/usr/bin/env bash\nwhile [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done\ncat "$BODY_FILE" > "$out"\nprintf 200\n');
    chmodSync(stub, 0o755);
    writeFileSync(join(dir, 'sdlc-config.json'), JSON.stringify({ devaudit: { base_url: 'https://devaudit.ai' } }));
    const r = spawnSync('bash', [join(ROOT, 'sdlc', 'files', '_common', 'scripts', 'check-entitlement.sh')], {
      cwd: dir,
      encoding: 'utf-8',
      env: { PATH: `${dir}:${process.env.PATH}`, BODY_FILE: join(dir, 'body.json'), DEVAUDIT_API_KEY: 'k', HOME: dir },
    });
    return { code: r.status ?? -1, out: `${r.stdout}${r.stderr}` };
  }

  it('passes an entitled example, names the plan and organisation, and fails a not-entitled one with the message', () => {
    for (const example of SCHEMA.examples) {
      const r = run(example);
      if (example.entitled === true) {
        expect(r.code).toBe(0);
        expect(r.out).toContain(`plan ${String(example.planId)}`);
        expect(r.out).toContain(`organisation ${String(example.organisationSlug)}`);
      } else {
        expect(r.code).toBe(1);
        expect(r.out).toContain(String(example.message));
      }
    }
  });
});
