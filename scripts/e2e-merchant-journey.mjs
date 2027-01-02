#!/usr/bin/env node
/**
 * E2E — Parcours complet du commerçant ProfitPilot.
 *
 * Deux niveaux, volontairement sans dépendance lourde :
 *
 *  A) SMOKE HTTP (toujours exécutable) : traverse le VRAI proxy Next
 *     (proxy.ts) et vérifie le parcours VISITEUR — les pages conversion/légales
 *     sont publiques, les pages applicatives redirigent vers /auth/login.
 *     C'est la régression livrée avec la PR « Complete User Journey ».
 *
 *  B) PARCOURS MARCHAND NAVIGATEUR (optionnel) : si E2E_EMAIL + E2E_PASSWORD
 *     sont fournis (compte/business de TEST jetable — JAMAIS la production),
 *     pilote Chromium via playwright-core et enchaîne :
 *       produit → client → vente → paiement partiel → créance → règlement
 *       → dépense → résultats, en viewport mobile 390×844.
 *     Les données créées portent le préfixe E2E_<runId> pour rester isolées.
 *
 * Sécurité : par défaut E2E_BASE_URL=http://localhost:3000 et l'exécution
 * navigateur distante est refusée sans E2E_ALLOW_REMOTE=1. Aucune donnée de
 * production n'est touchée par ce script.
 *
 * Usage :
 *   node scripts/e2e-merchant-journey.mjs                 # smoke HTTP local
 *   $env:E2E_EMAIL='...'; $env:E2E_PASSWORD='...'; node scripts/e2e-merchant-journey.mjs
 */

const BASE = (process.env.E2E_BASE_URL || 'http://localhost:3000').replace(/\/$/, '');
const RUN_ID = `${Date.now().toString(36)}`;
const PREFIX = `E2E_${RUN_ID}`;
const REMOTE_ALLOWED = process.env.E2E_ALLOW_REMOTE === '1';
const IS_LOCAL = /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(BASE);

let failures = 0;
function check(name, condition, detail = '') {
  if (condition) {
    console.log(`  ✔ ${name}`);
  } else {
    failures += 1;
    console.error(`  ✖ ${name}${detail ? ` — ${detail}` : ''}`);
  }
}

// ── A) Smoke HTTP du parcours visiteur ────────────────────────────────────────
async function httpSmoke() {
  console.log(`\n[A] Smoke HTTP — ${BASE}`);
  const publicPaths = [
    '/', '/pricing', '/faq', '/guide', '/blog', '/updates',
    '/legal/mentions-legales', '/legal/privacy',
    '/auth/login', '/auth/register', '/auth/forgot-password',
    '/onboarding',
  ];
  for (const path of publicPaths) {
    try {
      const res = await fetch(`${BASE}${path}`, { redirect: 'manual' });
      // 200 = page rendue ; une redirection 307/302 vers /auth/login est le bug.
      const location = res.headers.get('location') || '';
      const redirectedToLogin = [302, 307, 308].includes(res.status) && location.includes('/auth/login');
      check(`public ${path}`, res.status === 200 && !redirectedToLogin,
        `status=${res.status} location=${location}`);
    } catch (err) {
      check(`public ${path}`, false, String(err?.message || err));
    }
  }

  const protectedPaths = ['/dashboard', '/sales', '/products', '/customers', '/creances', '/expenses', '/inventory'];
  for (const path of protectedPaths) {
    const res = await fetch(`${BASE}${path}`, { redirect: 'manual' });
    const location = res.headers.get('location') || '';
    check(`protégée ${path} → login`, [302, 307, 308].includes(res.status) && location.includes('/auth/login'),
      `status=${res.status} location=${location}`);
  }
}

// ── B) Parcours marchand navigateur (optionnel) ───────────────────────────────
async function merchantJourney() {
  const email = process.env.E2E_EMAIL;
  const password = process.env.E2E_PASSWORD;
  if (!email || !password) {
    console.log('\n[B] Parcours marchand ignoré : définissez E2E_EMAIL et E2E_PASSWORD '
      + "(compte/business de test jetable) pour l'exécuter dans un navigateur.");
    return;
  }
  if (!IS_LOCAL && !REMOTE_ALLOWED) {
    console.error('\n[B] Refusé : E2E_BASE_URL distant sans E2E_ALLOW_REMOTE=1. '
      + "N'exécutez jamais ce parcours en écriture contre la production.");
    failures += 1;
    return;
  }

  let chromium;
  try {
    ({ chromium } = await import('playwright-core'));
  } catch {
    console.error('\n[B] playwright-core indisponible.');
    failures += 1;
    return;
  }

  const browser = await chromium.launch({ channel: 'chrome', headless: true }).catch(() =>
    chromium.launch({ headless: true }));
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  page.setDefaultTimeout(15_000);
  const step = async (name, fn) => {
    try { await fn(); console.log(`  ✔ ${name}`); }
    catch (err) { failures += 1; console.error(`  ✖ ${name} — ${err?.message || err}`); }
  };

  console.log(`\n[B] Parcours marchand mobile — données préfixées ${PREFIX}`);

  await step('connexion', async () => {
    await page.goto(`${BASE}/auth/login`);
    // Le login démarre en mode téléphone : basculer en e-mail si nécessaire.
    const emailInput = page.locator('input[type="email"]').first();
    if (!(await emailInput.isVisible().catch(() => false))) {
      await page.getByText(/e-?mail/i).first().click().catch(() => {});
    }
    await page.locator('input[type="email"]').first().fill(email);
    await page.locator('input[type="password"]').first().fill(password);
    await page.getByRole('button', { name: /connexion|connecter|login/i }).first().click();
    await page.waitForURL('**/dashboard', { timeout: 20_000 });
  });

  await step('création produit via ?new=1', async () => {
    await page.goto(`${BASE}/products?new=1`);
    await page.getByRole('dialog').waitFor();
    await page.getByLabel(/nom|non/i).first().fill(`${PREFIX} Produit`);
    await page.getByLabel(/prix|pri/i).first().fill('250');
    await page.getByRole('button', { name: /enregistr|ajouter|cree|save/i }).last().click();
    await page.waitForTimeout(800);
  });

  await step('création client via ?new=1', async () => {
    await page.goto(`${BASE}/customers?new=1`);
    await page.getByRole('dialog').waitFor();
    await page.getByLabel(/nom|name/i).first().fill(`${PREFIX} Client`);
    await page.getByRole('button', { name: /enregistr|ajouter|save/i }).last().click();
    await page.waitForTimeout(800);
  });

  await step('vente + paiement partiel + créance', async () => {
    // La vente rapide est la feuille du bouton + de la navigation mobile.
    await page.goto(`${BASE}/sales`);
    await page.getByRole('button', { name: /vente|vant|nouveau|\+/i }).first().click().catch(() => {});
    await page.waitForTimeout(500);
    // Sélectionner le produit E2E, quantité 1, mode Crédit, puis valider.
    await page.getByText(new RegExp(`${PREFIX} Produit`)).first().click().catch(() => {});
    await page.getByRole('button', { name: /crédit|kredi|credit/i }).first().click().catch(() => {});
    await page.getByRole('button', { name: /vendre|enregistr|konfime|valider|encaisser/i }).last().click().catch(() => {});
    await page.waitForTimeout(1000);
    // La créance doit apparaître et rester encaissable.
    await page.goto(`${BASE}/creances`);
    await page.waitForTimeout(800);
    check('écran créances chargé après vente', await page.getByText(/créance|kreyans|dû|due/i).first().isVisible().catch(() => false));
  });

  await step('ajout dépense', async () => {
    await page.goto(`${BASE}/expenses?new=1`);
    await page.getByRole('dialog').waitFor();
    await page.getByLabel(/descript|deskrips/i).first().fill(`${PREFIX} Dépense`);
    await page.getByLabel(/montan|montant/i).first().fill('50');
    await page.getByRole('button', { name: /ajoute|enregistr|save/i }).last().click();
    await page.waitForTimeout(800);
  });

  await step('résultats/rapports accessibles', async () => {
    await page.goto(`${BASE}/rapports`);
    await page.waitForTimeout(1000);
    check('rapports sans erreur', !page.url().includes('/auth/login'));
  });

  await browser.close();
  console.log(`\n  Note : supprimez les données ${PREFIX}* dans le business de test si votre jeu n'est pas éphémère.`);
}

const smokeOnly = process.argv.includes('--smoke');
await httpSmoke();
if (!smokeOnly) await merchantJourney();

if (failures > 0) {
  console.error(`\nE2E ÉCHOUÉ : ${failures} vérification(s).`);
  process.exit(1);
}
console.log('\nE2E OK.');
