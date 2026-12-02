import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

// DevAudit-Installer#1365 — the SRS index table and its sections stay in step, and the stated totals are the real ones.
// Three index rows had been merged onto the end of the row before them (a missing newline), and the stated total
// (435) had fallen behind the 457 sections.

const srs = readFileSync(resolve(dirname(fileURLToPath(import.meta.url)), '..', '..', 'docs', 'SRS.md'), 'utf8');
const sections = [...srs.matchAll(/^#### (REQ-[A-Z0-9-]+)/gm)].map((m) => m[1]!);
const rows = [...srs.matchAll(/^\| (REQ-[A-Z0-9-]+) +\|[^\n]*?\| *(Must|Should|Could|Won't) *\|/gm)].map((m) => ({ id: m[1]!, priority: m[2]! }));

describe('docs/SRS.md', () => {
  it('has no two index rows run together on one line', () => {
    const merged = srs.split('\n').filter((l) => l.includes('|| REQ-'));
    expect(merged.map((l) => l.slice(0, 80))).toEqual([]);
    // a row starts a line: the id is never found mid-line inside the table
    const midLine = [...srs.matchAll(/^\|[^\n]+\| (REQ-[A-Z0-9-]+) +\| [^\n]*\| (?:Must|Should|Could|Won't) +\|/gm)].map((m) => m[1]);
    expect(midLine).toEqual([]);
  });

  it('has exactly one index row for every requirement section, and no more', () => {
    const rowIds = rows.map((r) => r.id);
    expect(new Set(sections).size).toBe(sections.length);
    expect(new Set(rowIds).size).toBe(rowIds.length);
    expect(sections.filter((id) => !rowIds.includes(id))).toEqual([]);
    expect(rowIds.filter((id) => !sections.includes(id))).toEqual([]);
  });

  it('states the number of requirements and the MoSCoW split that the table has', () => {
    const stated = /^(\d+) requirements across the CLI/m.exec(srs);
    expect(stated, 'the "N requirements across the CLI" line').not.toBeNull();
    expect(Number(stated![1])).toBe(rows.length);
    const split = /\*\*MoSCoW:\*\* (\d+) Must · (\d+) Should · (\d+) Could · (\d+) Won't/.exec(srs);
    expect(split, 'the MoSCoW line').not.toBeNull();
    const count = (p: string) => rows.filter((r) => r.priority === p).length;
    expect(split!.slice(1).map(Number)).toEqual([count('Must'), count('Should'), count('Could'), count("Won't")]);
  });
});
