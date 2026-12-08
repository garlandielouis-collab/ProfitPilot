import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import dotenv from 'dotenv';

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const STAGING_ENV_PATH = path.join(projectRoot, '.env.staging.local');

const REQUIRED_KEYS = [
  'SUPABASE_ENV',
  'SUPABASE_STAGING_PROJECT_REF',
  'NEXT_PUBLIC_SUPABASE_URL',
  'NEXT_PUBLIC_SUPABASE_ANON_KEY',
  'SUPABASE_DB_URL',
  'STAGING_TEST_EMAIL',
  'STAGING_TEST_PASSWORD',
];

function isPlaceholder(value) {
  return /(?:^|[\s_])(?:your|example|placeholder|replace|change[-_ ]?me|xxxxx)(?:$|[\s._-])/i.test(value)
    || value.includes('...')
    || value.startsWith('<');
}

function jwtPayload(value) {
  const parts = value.split('.');
  if (parts.length !== 3) return null;

  try {
    return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
  } catch {
    return null;
  }
}

export function validateStagingEnv(env) {
  const errors = [];
  const missing = REQUIRED_KEYS.filter((key) => !String(env[key] ?? '').trim());

  if (missing.length) {
    errors.push(`Variables non configurées: ${missing.join(', ')}`);
  }
  if (env.SUPABASE_ENV !== 'staging') {
    errors.push('SUPABASE_ENV doit être exactement "staging".');
  }

  for (const key of REQUIRED_KEYS) {
    const value = String(env[key] ?? '').trim();
    if (value && isPlaceholder(value)) {
      errors.push(`${key} contient un placeholder, pas une valeur de configuration valide.`);
    }
  }

  if (env.SUPABASE_SERVICE_ROLE_KEY) {
    errors.push('SUPABASE_SERVICE_ROLE_KEY est interdite dans le profil staging de test.');
  }

  const projectRef = String(env.SUPABASE_STAGING_PROJECT_REF ?? '').trim();
  if (projectRef && !/^[a-z0-9]{20}$/.test(projectRef)) {
    errors.push('SUPABASE_STAGING_PROJECT_REF doit être la référence Supabase staging de 20 caractères.');
  }

  const supabaseUrl = String(env.NEXT_PUBLIC_SUPABASE_URL ?? '').trim();
  if (supabaseUrl && projectRef) {
    try {
      const parsed = new URL(supabaseUrl);
      if (parsed.protocol !== 'https:' || parsed.hostname !== `${projectRef}.supabase.co`) {
        errors.push('NEXT_PUBLIC_SUPABASE_URL ne correspond pas au projet staging déclaré.');
      }
    } catch {
      errors.push('NEXT_PUBLIC_SUPABASE_URL n’est pas une URL valide.');
    }
  }

  const anonKey = String(env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? '').trim();
  if (anonKey) {
    if (anonKey.startsWith('sb_secret_')) {
      errors.push('NEXT_PUBLIC_SUPABASE_ANON_KEY ne peut pas être une clé secrète Supabase.');
    } else if (anonKey.includes('.')) {
      const role = jwtPayload(anonKey)?.role;
      if (role === 'service_role') {
        errors.push('La clé fournie est une clé service_role; les tests RLS doivent utiliser la clé anon/publishable.');
      } else if (role !== 'anon') {
        errors.push('La clé JWT fournie n’est pas une clé anon Supabase valide.');
      }
    } else if (anonKey.startsWith('sb_publishable_')) {
      if (!/^sb_publishable_[A-Za-z0-9_-]{30,}$/.test(anonKey)) {
        errors.push('NEXT_PUBLIC_SUPABASE_ANON_KEY n’a pas le format d’une clé publishable Supabase.');
      }
    } else {
      errors.push('La clé Supabase doit être une clé anon JWT ou une clé sb_publishable_.');
    }
  }

  const dbUrl = String(env.SUPABASE_DB_URL ?? '').trim();
  if (dbUrl && projectRef) {
    try {
      const parsed = new URL(dbUrl);
      if (!['postgres:', 'postgresql:'].includes(parsed.protocol)) {
        errors.push('SUPABASE_DB_URL doit utiliser le protocole PostgreSQL.');
      } else {
        const username = decodeURIComponent(parsed.username);
        const hostMatchesProject = parsed.hostname === `db.${projectRef}.supabase.co`;
        const poolerUserMatchesProject = username.endsWith(`.${projectRef}`);
        if (!hostMatchesProject && !poolerUserMatchesProject) {
          errors.push('SUPABASE_DB_URL ne permet pas de confirmer le projet staging déclaré.');
        }
        if (!parsed.password || !parsed.pathname || parsed.pathname === '/') {
          errors.push('SUPABASE_DB_URL doit contenir les identifiants et le nom de la base staging.');
        }
        const sslmode = parsed.searchParams.get('sslmode');
        if (sslmode && !['require', 'verify-ca', 'verify-full'].includes(sslmode)) {
          errors.push('SUPABASE_DB_URL doit exiger TLS (sslmode=require ou supérieur).');
        }
      }
    } catch {
      errors.push('SUPABASE_DB_URL n’est pas une URL PostgreSQL valide.');
    }
  }

  const email = String(env.STAGING_TEST_EMAIL ?? '').trim();
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    errors.push('STAGING_TEST_EMAIL doit être une adresse e-mail valide.');
  }

  return { errors, missing };
}

export function readStagingEnv() {
  let contents;
  try {
    contents = readFileSync(STAGING_ENV_PATH, 'utf8');
  } catch {
    throw new Error('Profil .env.staging.local introuvable; aucun autre fichier .env ne sera chargé.');
  }

  const env = dotenv.parse(contents);
  const { errors } = validateStagingEnv(env);
  if (errors.length) {
    throw new Error(errors.join('\n'));
  }
  return env;
}

export function printStagingConfigStatus(env) {
  const { errors, missing } = validateStagingEnv(env);
  if (!errors.length) {
    console.log(`Profil staging valide pour ${env.SUPABASE_STAGING_PROJECT_REF}.`);
    return true;
  }

  if (missing.length) console.error(`Variables manquantes: ${missing.join(', ')}`);
  for (const error of errors) console.error(`- ${error}`);
  return false;
}
