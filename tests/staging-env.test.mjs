import test from 'node:test';
import assert from 'node:assert/strict';
import { validateStagingEnv } from '../scripts/staging-env.mjs';

test('empty staging configuration is rejected and reports missing variables', () => {
  const result = validateStagingEnv({});

  assert.ok(result.errors.length > 0);
  assert.ok(result.missing.includes('SUPABASE_DB_URL'));
  assert.ok(result.missing.includes('STAGING_TEST_PASSWORD'));
});

test('non-staging marker is rejected', () => {
  const result = validateStagingEnv({ SUPABASE_ENV: 'production' });

  assert.ok(result.errors.some((error) => error.includes('exactement "staging"')));
});

test('service-role credentials are rejected from staging RLS test configuration', () => {
  const result = validateStagingEnv({
    SUPABASE_ENV: 'staging',
    SUPABASE_SERVICE_ROLE_KEY: 'must-not-be-used',
  });

  assert.ok(result.errors.some((error) => error.includes('SERVICE_ROLE_KEY est interdite')));
});

test('a Supabase URL for another project is rejected', () => {
  const result = validateStagingEnv({
    SUPABASE_ENV: 'staging',
    SUPABASE_STAGING_PROJECT_REF: 'aaaaaaaaaaaaaaaaaaaa',
    NEXT_PUBLIC_SUPABASE_URL: 'https://bbbbbbbbbbbbbbbbbbbb.supabase.co',
  });

  assert.ok(result.errors.some((error) => error.includes('ne correspond pas au projet staging')));
});

test('placeholder values are never accepted as configured credentials', () => {
  const result = validateStagingEnv({
    SUPABASE_ENV: 'staging',
    SUPABASE_STAGING_PROJECT_REF: 'xxxxxxxxxxxxxxxxxxxx',
    NEXT_PUBLIC_SUPABASE_URL: 'https://xxxxx.supabase.co',
    NEXT_PUBLIC_SUPABASE_ANON_KEY: 'your_anon_key',
    SUPABASE_DB_URL: 'postgresql://user:password@localhost:5432/example',
    STAGING_TEST_EMAIL: 'test@example.com',
    STAGING_TEST_PASSWORD: 'change_me',
  });

  assert.ok(result.errors.some((error) => error.includes('placeholder')));
});

test('short publishable-key placeholders are rejected', () => {
  const result = validateStagingEnv({
    SUPABASE_ENV: 'staging',
    NEXT_PUBLIC_SUPABASE_ANON_KEY: 'sb_publishable_fake',
  });

  assert.ok(result.errors.some((error) => error.includes('format d’une clé publishable')));
});
