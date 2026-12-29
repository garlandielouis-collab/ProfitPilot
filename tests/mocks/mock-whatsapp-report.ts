// Mock de lib/whatsappReport pour les tests d'intégration
export function buildReminderMessage(_params: any): string {
  return 'Rappel de paiement';
}

export function buildWhatsAppLink(_phone: string | null, _message: string): string {
  return 'https://wa.me/';
}