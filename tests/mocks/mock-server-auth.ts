// Mock de lib/serverAuth pour les tests d'intégration
// Retourne un getBusinessContext qui utilise le MockSupabase global

import type { BusinessContext, Role, Permission } from '../../lib/serverAuth';

const supabase = (globalThis as any).__TEST_SUPABASE__;

const BUSINESS_ID = 'biz-11111111-1111-1111-1111-111111111111';
const USER_ID = 'user-1';

export function getBusinessContext(): BusinessContext {
  return {
    supabase,
    userId: USER_ID,
    businessId: BUSINESS_ID,
    exchangeRate: 1,
    exchangeRateSet: false,
    defaultCurrency: 'HTG' as const,
    role: 'owner' as Role,
    can: (_permission: Permission) => true,
    subscriptions: [],
  };
}

export const AUTH_UNREACHABLE = 'AuthUnreachableError';

export function isTransportFailure(_err: unknown): boolean {
  return false;
}