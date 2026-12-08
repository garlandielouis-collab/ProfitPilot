import { spawnSync } from 'node:child_process';
import { readStagingEnv } from './staging-env.mjs';

let env;
try {
  env = readStagingEnv();
} catch (error) {
  console.error(`Connexion PostgreSQL non vérifiée:\n${error.message}`);
  process.exit(1);
}

const databaseUrl = new URL(env.SUPABASE_DB_URL);
const sslmode = databaseUrl.searchParams.get('sslmode') ?? 'require';
const childEnv = {
  PATH: process.env.PATH ?? '',
  SystemRoot: process.env.SystemRoot ?? '',
  TEMP: process.env.TEMP ?? '',
  TMP: process.env.TMP ?? '',
  PGHOST: databaseUrl.hostname,
  PGPORT: databaseUrl.port || '5432',
  PGUSER: decodeURIComponent(databaseUrl.username),
  PGPASSWORD: decodeURIComponent(databaseUrl.password),
  PGDATABASE: decodeURIComponent(databaseUrl.pathname.slice(1)),
  PGSSLMODE: sslmode,
  PGCONNECT_TIMEOUT: '8',
  PGAPPNAME: 'profitpilot-staging-read-only-check',
};

const sql = [
  'BEGIN TRANSACTION READ ONLY;',
  "SELECT current_database(), current_user, current_setting('transaction_read_only');",
  'ROLLBACK;',
].join(' ');

const result = spawnSync('psql', [
  '-X',
  '--no-psqlrc',
  '--set',
  'ON_ERROR_STOP=1',
  '--tuples-only',
  '--no-align',
  '-c',
  sql,
], {
  env: childEnv,
  encoding: 'utf8',
  timeout: 15_000,
  windowsHide: true,
});

if (result.error) {
  console.error(result.error.code === 'ENOENT'
    ? 'Connexion PostgreSQL non vérifiée: psql est absent. Installez PostgreSQL client puis relancez.'
    : `Connexion PostgreSQL non vérifiée: ${result.error.message}`);
  process.exit(1);
}

if (result.status !== 0) {
  console.error('Connexion PostgreSQL staging échouée. Aucune écriture n’a été exécutée.');
  if (result.stderr.trim()) console.error(result.stderr.trim());
  process.exit(result.status ?? 1);
}

console.log(`Connexion staging PostgreSQL vérifiée (${env.SUPABASE_STAGING_PROJECT_REF}); transaction en lecture seule.`);
console.log(result.stdout.trim());
