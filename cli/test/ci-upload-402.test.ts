import { describe, it, expect } from 'vitest';
import { failureText } from '../src/lib/ci-upload.js';

// DevAudit-Installer#1346 — a 402 from the portal means no active subscription; the person-readable message is shown.

describe('failureText', () => {
  it('uses the message of a 402 body, then error, then the raw text', () => {
    expect(failureText(402, '{"error":"payment_required","message":"Your DevAudit subscription has ended."}')).toBe('Your DevAudit subscription has ended.');
    expect(failureText(402, '{"error":"payment_required"}')).toBe('payment_required');
    expect(failureText(402, '{}')).toBe('{}');
    expect(failureText(402, 'not json')).toBe('not json');
    expect(failureText(402, '{"message":42}')).toBe('{"message":42}');
  });

  it('leaves every other status as it was', () => {
    expect(failureText(500, '{"message":"boom"}')).toBe('{"message":"boom"}');
    expect(failureText(400, 'bad')).toBe('bad');
  });
});
