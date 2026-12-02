import { deleteAuth, readAuth } from '../../lib/auth.js';
import { AUTH_FILE } from '../../lib/paths.js';
import { logger } from '../../lib/logger.js';
import { unsetNpmRegistry, type NpmRunner } from '../../lib/npm-registry.js';

export async function runAuthLogout(deps: { readonly npm?: NpmRunner } = {}): Promise<void> {
  const log = logger();
  const baseUrl = (await readAuth().catch(() => null))?.base_url ?? 'https://devaudit.ai';
  const existed = await deleteAuth();
  if (existed) {
    log.success(`Removed cached token at ${AUTH_FILE}.`);
  } else {
    log.info('No cached token to remove.');
  }
  // DevAudit-Installer#1346: remove the npm registry entries `auth login` wrote. A failing npm is only a warning.
  if (!(await unsetNpmRegistry(baseUrl, deps.npm))) {
    log.warn('Could not remove the DevAudit registry from your npm config (it may not be set, or npm is missing). To remove it by hand: npm config delete --location=user @metasession.co:registry');
  }
}
