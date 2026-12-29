// Mock de lib/accounting/posting pour les tests d'intégration
export async function recordSalePaymentEntry() {
  // No-op en test
}

export async function recordSaleEntry() {}

export async function recordSaleCogs() {}

export async function recordPurchaseEntry() {}

export async function recordExpenseEntry() {}

export async function recordPurchasePaymentEntry() {}

export async function recordExpensePaymentEntry() {}

export async function postEvent() {
  return null;
}

export async function reverseDocumentEntries() {
  return 0;
}

export async function insertJournalEntry() {
  return 'mock-journal-entry-id';
}