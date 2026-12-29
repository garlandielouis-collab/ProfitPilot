// Mock de lib/serverAuth pour les tests d'intégration
// Le MockSupabase est injecté via globalThis.__TEST_SUPABASE__

export const AUTH_UNREACHABLE = 'AuthUnreachableError';

export function isTransportFailure() {
  return false;
}

export async function getBusinessContext() {
  const supabase = globalThis.__TEST_SUPABASE__;
  return {
    supabase,
    userId: 'user-1',
    businessId: 'biz-11111111-1111-1111-1111-111111111111',
    exchangeRate: 1,
    exchangeRateSet: false,
    defaultCurrency: 'HTG',
    role: 'owner',
    can: () => true,
    subscriptions: [],
  };
}