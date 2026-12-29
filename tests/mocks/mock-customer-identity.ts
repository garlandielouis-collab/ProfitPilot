// Mock de lib/customerIdentity pour les tests d'intégration
export function splitCustomerName(name: string): { first: string; last: string } {
  const parts = name.trim().split(/\s+/);
  return { first: parts[0] || '', last: parts.slice(1).join(' ') || '' };
}

export function placeholderEmail(_bizId: string, _first: string, _last: string, _suffix?: string): string {
  return 'placeholder@example.test';
}