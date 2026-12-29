// Mock de lib/customerIdentity pour les tests d'intégration
export function splitCustomerName(name) {
  const parts = name.trim().split(/\s+/);
  return { first: parts[0] || '', last: parts.slice(1).join(' ') || '' };
}

export function placeholderEmail() {
  return 'placeholder@example.test';
}