import { execa } from 'execa';

/**
 * DevAudit-Installer#1346 D4/D5 — the packages are served by the portal's npm registry (`<base>/api/npm/`), not by
 * public npm. `devaudit auth login` writes the user's npm config so `npx @metasession.co/devaudit-cli` and
 * `npm install` can reach it; `devaudit auth logout` removes it. The token is the person's own, stored the way npm
 * stores any registry token (`~/.npmrc`).
 */

export const NPM_SCOPE = '@metasession.co';

export interface NpmRegistryKeys {
  /** `@metasession.co:registry` */
  readonly registryKey: string;
  /** `<registry url>`: `https://host[:port][/path]/api/npm/` */
  readonly registryUrl: string;
  /** `//host[:port][/path]/api/npm/:_authToken` */
  readonly tokenKey: string;
}

export function npmRegistryKeys(baseUrl: string): NpmRegistryKeys {
  const url = new URL(baseUrl);
  const path = url.pathname.replace(/\/+$/, '');
  return {
    registryKey: `${NPM_SCOPE}:registry`,
    registryUrl: `${url.protocol}//${url.host}${path}/api/npm/`,
    tokenKey: `//${url.host}${path}/api/npm/:_authToken`,
  };
}

export type NpmRunner = (args: readonly string[]) => Promise<{ readonly exitCode: number }>;

export const defaultNpm: NpmRunner = async (args) => {
  try {
    const r = await execa('npm', [...args], { reject: false, timeout: 20_000 });
    return { exitCode: r.exitCode ?? 1 };
  } catch {
    return { exitCode: 1 };
  }
};

/** Sets both keys in the user's npm config. Never throws; false means npm failed (the caller prints the commands to run by hand). */
export async function setNpmRegistry(baseUrl: string, token: string, run: NpmRunner = defaultNpm): Promise<boolean> {
  const keys = npmRegistryKeys(baseUrl);
  const a = await run(['config', 'set', '--location=user', keys.registryKey, keys.registryUrl]);
  const b = await run(['config', 'set', '--location=user', keys.tokenKey, token]);
  return a.exitCode === 0 && b.exitCode === 0;
}

/** Removes both keys from the user's npm config. Never throws. */
export async function unsetNpmRegistry(baseUrl: string, run: NpmRunner = defaultNpm): Promise<boolean> {
  const keys = npmRegistryKeys(baseUrl);
  const a = await run(['config', 'delete', '--location=user', keys.registryKey]);
  const b = await run(['config', 'delete', '--location=user', keys.tokenKey]);
  return a.exitCode === 0 && b.exitCode === 0;
}

/** The two commands for a person to run by hand when `npm` failed. The token is never printed. */
export function npmRegistryManualCommands(baseUrl: string): readonly string[] {
  const keys = npmRegistryKeys(baseUrl);
  return [
    `npm config set --location=user ${keys.registryKey} ${keys.registryUrl}`,
    `npm config set --location=user ${keys.tokenKey} <your DevAudit token>`,
  ];
}
