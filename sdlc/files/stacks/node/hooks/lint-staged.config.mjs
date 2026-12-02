/**
 * lint-staged configuration for Metasession SDLC node-stack consumers.
 *
 * Runs on staged files only via the pre-commit husky hook:
 *   - TS/JS sources: ESLint --fix (only when the project has an ESLint config) then Prettier --write
 *   - Other files:   Prettier --write
 *
 * Consumer projects can override by replacing this file. The sync script
 * re-copies it on every run, so persistent local overrides should live
 * in a separate file (.lintstagedrc.json, etc.) which takes precedence.
 *
 * devaudit-installer#1370 — ESLint with no config exits with its migration message and failed every commit of a new
 * project. It now runs only when a config exists: `package.json` "eslintConfig", or an `eslint.config.*` /
 * `.eslintrc*` file anywhere in the repository (a monorepo keeps its own per package). One line says when it is
 * skipped.
 */

import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';

const ESLINT_CONFIG_FILES = [
  'eslint.config.js',
  'eslint.config.mjs',
  'eslint.config.cjs',
  'eslint.config.ts',
  'eslint.config.mts',
  'eslint.config.cts',
  '.eslintrc',
  '.eslintrc.js',
  '.eslintrc.cjs',
  '.eslintrc.json',
  '.eslintrc.yaml',
  '.eslintrc.yml',
];

function hasEslintConfig() {
  if (ESLINT_CONFIG_FILES.some((file) => existsSync(file))) return true;
  try {
    if (JSON.parse(readFileSync('package.json', 'utf8')).eslintConfig) return true;
  } catch {
    // no package.json, or not JSON: fall through to the repository search
  }
  try {
    const found = execFileSync(
      'git',
      ['ls-files', '--cached', '--others', '--exclude-standard', '--', ':(glob)**/eslint.config.*', ':(glob)**/.eslintrc*'],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] },
    );
    return found.trim() !== '';
  } catch {
    return false;
  }
}

const eslint = hasEslintConfig();
if (!eslint) console.log('lint-staged: no ESLint config found, skipping eslint (add eslint.config.mjs to turn it on).');

export default {
  '*.{ts,tsx,js,jsx}': [...(eslint ? ['eslint --fix'] : []), 'prettier --write'],
  '*.{json,css,md,yml,yaml}': ['prettier --write'],
};
