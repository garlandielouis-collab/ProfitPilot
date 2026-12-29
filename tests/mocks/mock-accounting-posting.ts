// Mock de lib/accounting/posting pour les tests d'intégration
export async function recordSalePaymentEntry(_params: any): Promise<void> {
  // No-op en test : l'écriture comptable n'est pas vérifiée ici
}

export async function recordSaleEntry(_params: any): Promise<void> {
  // No-op en test
}

export async function recordSaleCogs(_saleId: string, _ctx: any): Promise<void> {
  // No-op en test
}

export async function recordPurchaseEntry(_params: any): Promise<void> {
  // No-op en test
}

export async function recordExpenseEntry(_params: any): Promise<void> {
  // No-op en test
}

export async function recordPurchasePaymentEntry(_params: any): Promise<void> {
  // No-op en test
}

export async function recordExpensePaymentEntry(_params: any): Promise<void> {
  // No-op en test
}

export async function postEvent(_refType: string, _event: string, _refId: string, _ctx: any): Promise<string | null> {
  return null;
}

export async function reverseDocumentEntries(_refType: string, _refId: string, _reason: string, _opts?: any): Promise<number> {
  return 0;
}

export async function insertJournalEntry(_payload: any): Promise<string> {
  return 'mock-journal-entry-id';
}