import { createClient } from '@supabase/supabase-js';
import { readStagingEnv } from './staging-env.mjs';

let env;
try {
  env = readStagingEnv();
} catch (error) {
  console.error(`Test RLS bloqué:\n${error.message}`);
  process.exit(1);
}

const supabase = createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, {
  auth: {
    autoRefreshToken: false,
    persistSession: false,
  },
});

try {
  const { data: authData, error: authError } = await supabase.auth.signInWithPassword({
    email: env.STAGING_TEST_EMAIL,
    password: env.STAGING_TEST_PASSWORD,
  });

  if (authError || !authData.session || !authData.user) {
    console.error('Test RLS bloqué: authentification du compte staging normale impossible.');
    process.exitCode = 1;
  } else {
    const claims = JSON.parse(Buffer.from(authData.session.access_token.split('.')[1], 'base64url').toString('utf8'));
    if (claims.role !== 'authenticated') {
      console.error('Test RLS refusé: le jeton connecté ne porte pas le rôle authenticated.');
      process.exitCode = 1;
    } else {
      const { data, error } = await supabase.from('businesses').select('id').limit(1);
      if (error) {
        console.error('Test RLS échoué: la lecture authentifiée de businesses a été refusée.');
        process.exitCode = 1;
      } else {
        console.log(`Test RLS staging exécuté avec un compte normal (authenticated); lignes visibles: ${data.length}.`);
      }
    }
  }
} finally {
  const { error } = await supabase.auth.signOut();
  if (error) console.warn('La session de test staging n’a pas pu être fermée proprement.');
}
