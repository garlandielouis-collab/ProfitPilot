// ─────────────────────────────────────────────────────────────────────────────
// ProfitPilot — Données de démonstration : « Boutique Marie · Les Cayes »
//
// Ce fichier contient les chiffres de démonstration utilisés dans les écrans
// avant que le marchand n'ait ses propres données. Ils proviennent de la
// Bible du design (sections 5 à 7) et sont présentés comme tels : jamais comme
// des données réelles.
// ─────────────────────────────────────────────────────────────────────────────

export const demoBusiness = {
  id: 'boutique-marie',
  name: 'Boutique Marie · Les Cayes',
  sector: 'Commerce général',
  location: 'Les Cayes, Haïti',
  defaultCurrency: 'HTG' as const,
  exchangeRate: 131, // 1 USD = 131 HTG (taux de démonstration)
  memberCount: 3,
  productCount: 128,
  onboardingStep: 4,
  onboardingTotal: 5,
  onboardingPercent: 80,
  plan: 'Kwasans',
  planName: 'Business Pilot',
  membersUsed: 3,
  membersLimit: 3,
  businessesUsed: 1,
  businessesLimit: 3,
};

// ── Tableau de bord (5.1) ──────────────────────────────────────────────────

export const dashboardKPIs = [
  { label: 'Ventes du jour', value: '48 500', unit: 'HTG', variation: '+14 %', variationType: 'positive', icon: 'dollar-sign', color: 'emerald' },
  { label: 'Profit', value: '12 800', unit: 'HTG', variation: '+8 %', variationType: 'positive', icon: 'trending-up', color: 'emerald' },
  { label: 'Argent en caisse', value: '85 300', unit: 'HTG', variation: '+5 200', variationType: 'positive', icon: 'wallet', color: 'emerald' },
  { label: 'Créances', value: '15 400', unit: 'HTG', subLabel: '6 clients', variationType: 'neutral', icon: 'user', color: 'muted' },
];

export const dashboardInventoryAlert = {
  title: 'Rupture imminente',
  product: 'Café',
  quantity: 6,
  daysLeft: '≈ 3 jours de vente',
  icon: 'coffee',
  color: 'danger',
};

export const dashboardGoal = {
  title: 'Objectif du mois',
  percent: 69.8,
  reached: '837 600',
  target: '1,2 M HTG',
};

// ── Ventes (5.2) ───────────────────────────────────────────────────────────

export const todaySales = [
  { time: '08:31', method: 'Espèces', status: 'Synchronisée', amount: '1 200 HTG' },
  { time: '09:15', method: 'MonCash', status: 'En attente', amount: '2 400 HTG' },
  { time: '10:02', method: 'Espèces', status: 'Synchronisée', amount: '800 HTG' },
  { time: '11:47', method: 'Crédit', status: 'Synchronisée', amount: '3 600 HTG' },
  { time: '13:20', method: 'NatCash', status: 'En attente', amount: '1 900 HTG' },
];

// ── Produits (5.3) ─────────────────────────────────────────────────────────

export const products = [
  { id: 'p1', name: 'Savon Karité 250 g', category: 'Hygiène', price: 395, cost: 266, stock: 4345, margin: 33, status: 'ok' },
  { id: 'p2', name: 'Café grillé 500 g', category: 'Épicerie', price: 650, cost: 420, stock: 6, margin: 35, status: 'low' },
  { id: 'p3', name: 'Huile végétale 1L', category: 'Épicerie', price: 850, cost: 620, stock: 12, margin: 27, status: 'low' },
  { id: 'p4', name: 'Riz blanc 2 kg', category: 'Épicerie', price: 450, cost: 340, stock: 89, margin: 24, status: 'ok' },
  { id: 'p5', name: 'Dentifrice 100 ml', category: 'Hygiène', price: 220, cost: 150, stock: 234, margin: 32, status: 'ok' },
  { id: 'p6', name: 'Lait en poudre 400 g', category: 'Épicerie', price: 780, cost: 590, stock: 2, margin: 24, status: 'critical' },
  { id: 'p7', name: 'Jus d\'orange 1L', category: 'Boissons', price: 320, cost: 210, stock: 156, margin: 34, status: 'ok' },
  { id: 'p8', name: 'Bougie parfumée', category: 'Maison', price: 550, cost: 380, stock: 44, margin: 31, status: 'ok' },
];

// ── Créances (5.8) ─────────────────────────────────────────────────────────

export const receivables = [
  { id: 'c1', name: 'Rose-Marie L.', amount: '2 400 HTG', status: 'En retard', days: 5 },
  { id: 'c2', name: 'Jean-Pierre D.', amount: '3 000 HTG', status: 'À relancer', days: 2 },
  { id: 'c3', name: 'Marc Antoine T.', amount: '10 000 HTG', status: 'À relancer', days: 1 },
];

// ── Dettes et paiements (5.9) ──────────────────────────────────────────────

export const supplierDebts = [
  { name: 'Moulin Saint-Louis', amount: '38 000 HTG', due: '10 déc.' },
  { name: 'Import Caraïbes', amount: '4 510 HTG', due: '18 déc.' },
];

export const pendingPayments = [
  { operator: 'MonCash', amount: '2 400 HTG', time: '14:32', ref: '…4829', match: 'vente n° 2039' },
  { operator: 'NatCash', amount: '1 900 HTG', time: '13:20', ref: '…1173', match: 'vente n° 2038' },
  { operator: 'Espèces', amount: '800 HTG', time: '10:02', ref: '…0041', match: 'vente n° 2037' },
];

// ── Clients (5.10) ─────────────────────────────────────────────────────────

export const customers = [
  { id: 'c1', name: 'Jean-Pierre D.', phone: '…4472', total: '12 400 HTG', credit: '2 000 HTG', last: '02 déc.' },
  { id: 'c2', name: 'Rose-Marie L.', phone: '…8819', total: '8 900 HTG', credit: '2 400 HTG', last: '29 nov.' },
  { id: 'c3', name: 'Marc Antoine T.', phone: '…1103', total: '21 500 HTG', credit: '0 HTG', last: '25 nov.' },
];

// ── Équipe (5.11) ──────────────────────────────────────────────────────────

export const teamMembers = [
  { id: 't1', name: 'Marie L.', role: 'Gérante', sales: '48 500 HTG', gap: '+2 400', chart: [1200, 2400, 1800, 3200, 4800] },
  { id: 't2', name: 'Jean D.', role: 'Caissier', sales: '32 100 HTG', gap: '-800', chart: [800, 1600, 2400, 3200, 4000] },
  { id: 't3', name: 'Sophie M.', role: 'Comptable', sales: '-', gap: '-', chart: [0, 0, 0, 0, 0] },
];

// ── Rentabilité (6.1) ──────────────────────────────────────────────────────

export const profitabilityRanking = [
  { rank: 1, name: 'Savon Karité 250 g', margin: 68, sales: 86, share: 34, color: 'emerald' },
  { rank: 2, name: 'Huile végétale 1L', margin: 27, sales: 45, share: 18, color: 'emerald' },
  { rank: 3, name: 'Riz blanc 2 kg', margin: 24, sales: 112, share: 15, color: 'warning' },
  { rank: 4, name: 'Dentifrice 100 ml', margin: 32, sales: 67, share: 12, color: 'emerald' },
  { rank: 5, name: 'Jus d\'orange 1L', margin: 34, sales: 34, share: 11, color: 'emerald' },
  { rank: 6, name: 'Lait en poudre 400 g', margin: 24, sales: 12, share: 4, color: 'danger' },
];

export const championProduct = {
  name: 'Savon Karité 250 g',
  margin: 34,
  share: '34 % de votre marge',
  advice: 'Gardez-le toujours en stock',
};

// ── Rapports (6.2) ─────────────────────────────────────────────────────────

export const reportsKPIs = [
  { label: 'Chiffre d\'affaires', value: '1 248 600', unit: 'HTG', variation: '+22 %', variationType: 'positive' },
  { label: 'Marge brute', value: '387 100', unit: 'HTG', variation: '+18 %', variationType: 'positive' },
  { label: 'Dépenses', value: '171 000', unit: 'HTG', variation: '+4 %', variationType: 'negative' },
  { label: 'Résultat net', value: '216 100', unit: 'HTG', variation: '+31 %', variationType: 'positive' },
];

// ── Abonnement (7.6) ───────────────────────────────────────────────────────

export const subscriptionPlans = [
  {
    name: 'Ti Machann · Esansyel',
    subtitle: '1 boutique · 1 membre',
    features: ['Ventes et caisse', 'Mode hors ligne', 'Créances', 'Produits', 'Export'],
    button: 'Offre de base',
    variant: 'default',
  },
  {
    name: 'Business Pilot · Kwasans',
    subtitle: '1 boutique · 3 membres',
    features: ['Tout Esansyel', 'Analyses et rentabilité', 'Rapports', 'Pilot AI', 'Boutique en ligne', 'Équipe'],
    button: 'Votre offre',
    variant: 'current',
  },
  {
    name: 'Expert · Elit',
    subtitle: '3 boutiques · membres illimités',
    features: ['Multi-boutiques', 'Rôles avancés', 'Prévisions', 'Automatisations'],
    button: 'Passer à Elit',
    variant: 'navy',
  },
];

export const referralInfo = {
  link: 'profitpilot.app/r/marie-cayes',
  referred: 2,
  target: '2 commerçants parrainés',
};

// ── Tenant Security (sécurité tenant) ──────────────────────────────────────

export const tenantSecurityFixtures = {
  businesses: [
    { id: 'tenant-1', name: 'Boutique Marie', ownerId: 'user-1' },
    { id: 'tenant-2', name: 'Boutique Jean', ownerId: 'user-2' },
  ],
  users: [
    { id: 'user-1', email: 'marie@boutique.ht' },
    { id: 'user-2', email: 'jean@boutique.ht' },
    { id: 'user-3', email: 'admin@boutique.ht' },
  ],
  members: [
    { businessId: 'tenant-1', userId: 'user-1', role: 'owner', isActive: true },
    { businessId: 'tenant-1', userId: 'user-3', role: 'admin', isActive: true },
    { businessId: 'tenant-2', userId: 'user-2', role: 'owner', isActive: true },
  ],
  invitations: [
    { id: 'inv-1', businessId: 'tenant-1', email: 'admin@boutique.ht', role: 'admin', status: 'pending', token: 'tok-1' },
    { id: 'inv-2', businessId: 'tenant-2', email: 'viewer@boutique.ht', role: 'viewer', status: 'pending', token: 'tok-2' },
  ],
  reviews: [
    { id: 'rev-1', invitationId: 'inv-1', status: 'approved', decision: 'approved', reviewedBy: 'user-1' },
    { id: 'rev-2', invitationId: 'inv-2', status: 'pending', decision: 'pending', reviewedBy: null },
  ],
};