import { readFileSync } from 'node:fs';
import { printStagingConfigStatus, STAGING_ENV_PATH } from './staging-env.mjs';
import dotenv from 'dotenv';

let contents;
try {
  contents = readFileSync(STAGING_ENV_PATH, 'utf8');
} catch {
  console.error('Profil .env.staging.local introuvable. Aucun autre fichier .env ne sera chargé.');
  process.exit(1);
}

if (!printStagingConfigStatus(dotenv.parse(contents))) process.exit(1);
