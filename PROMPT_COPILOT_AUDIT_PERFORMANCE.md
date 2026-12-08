# Prompt — Audit de performance de ProfitPilot, fonctionnalité par fonctionnalité

> **Comment s'en servir.** Ouvre `D:\Profitpilot` dans VS Code, ouvre Copilot Chat en mode **Agent** (ou Ask avec `@workspace`), et colle tout ce qui suit la ligne `=== PROMPT ===`.
> Le dossier est trop gros pour un seul passage : traite **un module à la fois**. Écris par exemple « Audite le module 4.1 » après avoir collé le prompt, puis passe au suivant.
> Le prompt décrit le code de la branche `main` tel qu'il était le 2 décembre 2026, bibliothèque d'images produits comprise.

=== PROMPT ===

## 1. Ta mission

Tu es un ingénieur performance senior spécialisé en Next.js (App Router) et Supabase/PostgreSQL. Tu audites **ProfitPilot**, une application de gestion pour petits commerçants haïtiens : ventes, stock, crédit clients, dépenses, comptabilité, boutique en ligne. Elle est en français et en kreyòl.

Les utilisateurs ont des **téléphones Android d'entrée de gamme**, une **connexion 3G instable** et souvent **pas de réseau du tout**. Une vente doit s'enregistrer en moins de 10 secondes. Chaque requête, chaque kilo-octet de JavaScript et chaque re-rendu compte.

Pour le module demandé, tu dois :

1. **Lire le code réel** des fichiers listés (ne te fie pas seulement à ma description).
2. **Vérifier que la logique décrite est bien celle du code.** Si elles divergent, signale-le.
3. **Chercher toutes les erreurs de performance**, avec la grille de la section 2.
4. **Confirmer ou infirmer** chaque « point suspect » que je liste. Je les ai repérés par lecture rapide : ils peuvent être faux.
5. **Proposer une correction** pour chaque problème confirmé, sans changer le comportement visible ni les règles de la section 3.

Ne modifie aucun fichier tant que je ne te l'ai pas demandé. Commence par le rapport.

## 2. Grille de vérification (pour chaque module)

**Base de données (Supabase / Postgres)**
- N+1 : une requête `await` dans une boucle `for` / `forEach` / `map`. Proposer un lot (`.in()`, `upsert` en tableau) ou une fonction SQL (`rpc`).
- Requêtes indépendantes faites l'une après l'autre au lieu de `Promise.all`.
- `select('*')` alors que l'écran n'utilise que quelques colonnes.
- Requêtes **sans borne** : pas de `.limit()` / `.range()`, ni de filtre de date, sur une table qui grossit (ventes, lignes de vente, écritures, mouvements de stock, notifications).
- Filtre `business_id` manquant : fuite multi-tenant si la RLS est mal posée, et scan inutile dans tous les cas.
- Index manquants : pour chaque filtre ou tri fréquent (`business_id` + date, `business_id` + `deleted_at`, `sale_id`, `product_id`), vérifier dans `supabase/migrations/` qu'un index existe. Sinon, écrire le `CREATE INDEX` proposé.
- Vues (`v_receivables`, `v_monthly_kpis`, `v_product_profitability`…) recalculées sur tout l'historique à chaque appel.
- Agrégations faites en JavaScript sur des milliers de lignes, alors qu'un `sum` / `group by` SQL suffirait.
- Lecture-modification-écriture non atomique (lire le stock, puis l'écrire) : risque de course **et** d'allers-retours inutiles.

**Serveur Next.js**
- Server actions appelées en boucle depuis le client, ou plusieurs fois pour la même donnée au même rendu.
- Absence de cache là où la donnée change rarement (offre, réglages, taux du jour, plan comptable).
- Appels réseau externes (taux de change, IA, Resend, fal) sans timeout ni repli.
- Routes cron qui traitent toutes les entreprises en série.

**Client React**
- Composants client géants (plus de 30 Ko) qui pourraient être découpés ou chargés à la demande (`next/dynamic`) : modales, graphiques `recharts`, scanner `html5-qrcode`, `react-markdown`, `framer-motion`.
- Re-rendus : objets ou fonctions recréés à chaque rendu et passés en props, contexte (`CompanyContext`) dont la valeur change trop souvent, listes sans `key` stable, calculs coûteux hors `useMemo`.
- Listes longues (produits, ventes, clients) rendues en entier sans pagination ni virtualisation.
- `useEffect` qui refait un appel serveur à chaque changement de dépendance instable.
- Données rechargées à chaque ouverture d'écran alors que TanStack Query (`lib/queryKeys.ts`) pourrait les garder en cache.
- Images : taille, `loading="lazy"`, format. Les photos de la bibliothèque sont des WebP de 480 px (~7 Ko). Vérifier qu'aucun envoi de photo par le marchand n'est affiché en pleine résolution dans une vignette.

**Hors ligne et réseau faible**
- Tout ce qui bloque une vente quand le réseau est absent ou lent.
- Taille du JavaScript chargé avant que la vente rapide soit utilisable.

## 3. Règles du produit à ne jamais casser en corrigeant

- **Le socle n'est jamais verrouillé.** Enregistrer une vente, une dépense ou une créance, travailler hors ligne, séparer l'argent de la maison de celui du commerce, exporter ses données : disponible dans les trois offres.
- **Gating par offre, jamais en dur.** Client : `canUse(feature)` (`contexts/CompanyContext.tsx`) ou `useShowsFeature()` / `PlanGate` (`components/PlanLock.tsx`). Serveur : `assertFeature()`. La liste des fonctionnalités par offre vit dans `lib/planFeatures.ts`, et seulement là.
- **Chaque offre n'affiche que ce qu'elle couvre.** `LOCKED_FEATURES_VISIBLE = false` dans `components/PlanLock.tsx` : les entrées hors offre sont retirées des menus (`usePlanSections`) et non affichées verrouillées. L'écran verrouillé (`RouteFeatureGate`) ne sert qu'aux adresses ouvertes directement.
- **Multi-tenant.** Toute lecture ou écriture est limitée à l'entreprise active (`getBusinessContext()`, `verifyBusinessAccess()` dans `lib/serverAuth.ts`). La RLS Supabase est une seconde barrière, pas la seule.
- **Multi-devise HTG / USD.** Les montants gardent leur devise d'origine et un montant converti. Le taux appliqué est celui enregistré, jamais recalculé en silence.
- **Comptabilité en partie double.** Chaque vente, achat ou dépense produit une écriture via `lib/accounting/posting.ts`. Un échec d'écriture est consigné dans `journal_posting_failures`, et non perdu.
- **Interface bilingue** `{ fr, ht }` via `t()`. Ne retire aucune traduction.

## 4. Architecture transversale (à lire avant tout module)

| Brique | Fichiers | Logique |
|---|---|---|
| Stack | `package.json`, `next.config.mjs`, `vercel.json` | Next.js 16 App Router, React 18, Supabase (`@supabase/ssr`), TanStack Query, Tailwind, PWA. Déployé sur Vercel avec deux crons : quotidien 11 h UTC, hebdomadaire le dimanche 23 h UTC. |
| Session et entreprise | `lib/serverAuth.ts`, `proxy.ts`, `contexts/CompanyContext.tsx`, `app/actions/company.ts` | Le proxy protège les routes privées (`lib/publicRoutes.ts`). Le contexte client charge une fois l'entreprise active, le rôle, l'offre et les fonctionnalités, puis expose `can()` (permission) et `canUse()` (offre). Les actions serveur relisent l'entreprise par `getBusinessContext()`. |
| Offres | `lib/plans.ts`, `lib/planFeatures.ts`, `lib/entitlements.ts`, `lib/trial.ts`, `lib/quotas.ts`, `lib/planPreview.ts` | Trois offres : Esansyel (« Ti Machann », 1 000 G), Kwasans (« Business Pilot », 2 500 G), Elit (« Expert », 7 500 G). Quotas : boutiques 1/1/3, membres 1/3/∞, produits actifs 50/∞/∞, questions IA par mois 0/30/∞, crédits IA 0/100/500. Les droits ponctuels (parrainage) passent par `feature_grants`. L'aperçu d'offre (`planPreview`) simule une offre côté client. |
| Navigation | `components/nav.tsx`, `components/AppShell.tsx`, `components/Sidebar.tsx`, `app/plus/page.tsx`, `components/PlanLock.tsx` | `ROUTE_FEATURE` associe chaque route à sa fonctionnalité. Les menus sont filtrés par `usePlanSections()`. |
| Rôles | `lib/rbac.ts`, `app/actions/rbac.ts` | Permissions `domaine:action` (`products:write`, `settings:write`…) vérifiées par `requirePermission()`. |
| Hors ligne | `lib/offlineQueue.ts`, `components/offline/OfflineSalesSync.tsx`, `public/sw.js` | Les ventes faites sans réseau vont dans IndexedDB avec une référence client unique (`newClientRef`), puis sont rejouées au retour du réseau. Le serveur déduplique par cette référence. |
| Devises | `lib/currency.ts`, `app/actions/exchangeRate.ts` | Taux USD→HTG par entreprise, rafraîchi depuis open.er-api.com, avec repli sur frankfurter.app. |
| Comptabilité | `lib/accounting/posting.ts`, `lib/accountingEngine.ts`, `app/actions/accounting.ts`, `lib/chartOfAccounts.ts` | Écritures générées par événement (vente, achat, dépense). Échecs consignés puis rejoués (`retryPostingFailures`). Rapprochement des oublis (`reconcileMissing*`). |

## 5. Les modules

Pour chaque module : la logique attendue, les fichiers, puis les points à vérifier en priorité.

### 5.1 Vente rapide et vente complète — `quick_sale`, `sale_discount`, `whatsapp_receipt`, `manual_fx_sale` (socle)

**Logique.** Le marchand touche un favori (tuile avec photo), ajuste la quantité, choisit le paiement (espèces, MonCash, NatCash, crédit) et valide. `createSaleAction` :
1. vérifie l'accès ;
2. déduplique par référence client (rejeu hors ligne) ;
3. résout le client si la vente est à crédit ;
4. lit le stock (`warehouse_stock` + `products`) et le coût des variantes ;
5. attribue un numéro de facture (avec plusieurs tentatives en cas de collision) ;
6. insère la vente puis ses lignes ;
7. décrémente le stock et écrit les mouvements ;
8. met à jour le crédit du client ;
9. écrit l'écriture comptable.

En cas d'erreur, `rollbackSale` défait ce qui a été fait. Le reçu peut partir sur WhatsApp. Une vente en USD garde sa devise et le taux saisi.

**Fichiers.** `components/sales/QuickSaleForm.tsx`, `components/NewSaleForm.tsx`, `app/sales/page.tsx`, `app/actions/sales.ts`, `components/SaleInvoiceModal.tsx`, `app/actions/invoice.ts`, `components/SalesHistoryTable.tsx`.

**Points suspects.**
- Dans `createSaleAction`, la boucle sur `data.items` fait **jusqu'à trois requêtes par article** (lecture de `warehouse_stock`, mise à jour, insertion dans `inventory_movements`), plus le repli sur `products`. Un panier de 10 articles donne 30 allers-retours. Évaluer une fonction SQL transactionnelle (`create_sale` en `rpc`) qui ferait tout en une fois et supprimerait aussi la course sur le stock.
- La lecture puis l'écriture du stock n'est pas atomique : deux caissiers sur le même produit peuvent écraser le décompte.
- `nextInvoiceRank` suivi de tentatives d'insertion : vérifier le coût en cas de forte concurrence et l'existence d'un index unique (`business_id`, numéro).
- `QuickSaleForm` appelle `getProductsAction()` dans un `useEffect` à chaque montage : vérifier le cache (TanStack Query ou copie locale pour le hors-ligne).
- `getSalesMetrics` / `getSalesCRMData` : vérifier que les bornes de date sont posées.

### 5.2 Hors ligne — `offline_mode` (socle)

**Logique.** Sans réseau, la vente part dans la file IndexedDB. `OfflineSalesSync` la rejoue au retour du réseau, dans l'ordre, sans doublon (référence client).

**Fichiers.** `lib/offlineQueue.ts`, `components/offline/OfflineSalesSync.tsx`, `components/RegisterSW.tsx`, `public/sw.js`.

**À vérifier.**
- Les rejeux se font-ils un par un en série ?
- Un échec bloque-t-il la file ?
- Combien de fois la synchronisation se déclenche-t-elle (événement `online` + intervalle) ?
- Le service worker met-il vraiment en cache l'écran de vente et ses données ?

### 5.3 Produits et bibliothèque d'images — `product_library`, `unlimited_products` (Kwasans)

**Logique.** CRUD des fiches produits : nom, prix d'achat et de vente, devise, stock, seuil, catégorie, code-barres, photo. Esansyel est limité à 50 produits actifs ; un produit archivé ne compte plus. Une fiche sans photo affiche **à la volée** l'image de `public/bibliotheque/` qui correspond à son nom (`libraryMatch`, mot entier, accents ignorés, 17 images). Le marchand peut choisir une image dans une grille ; elle est alors enregistrée dans `image_url`. Le calculateur de marge (`margin_calculator`) et le simulateur de prix (`price_simulator`) ne s'affichent qu'à partir de Kwasans.

**Fichiers.** `app/products/page.tsx`, `app/products/ProductsClient.tsx` (environ 56 Ko, client), `app/actions/products.ts`, `app/actions/quickCreate.ts`, `lib/productLibrary.ts`, `public/bibliotheque/*.webp`, `components/margin/MarginCalculator.tsx`, `components/pricing/PriceSimulator.tsx`.

**Points suspects.**
- `getProductsAction` charge **tous** les produits de l'entreprise, sans `limit` ni pagination, triés par nom. Sans limite à Kwasans et Elit, vérifier ce qui se passe avec 2 000 fiches, et la présence d'un index (`business_id`, `name`).
- `ProductsClient` appelle `libraryMatch(product.name)` dans **chaque carte à chaque rendu**. Le coût est faible (17 × ~8 mots-clés), mais sur une grande liste il faut le mémoriser par nom (`useMemo` ou un cache `Map`).
- `ProductsClient` fait 56 Ko côté client : découper la modale de fiche, le calculateur et le simulateur en `next/dynamic`.
- Vérifier que le quota de 50 produits est contrôlé **côté serveur** à la création, pas seulement dans l'interface.

### 5.4 Stock et inventaire — `low_stock_badge` (socle) ; `low_stock_alerts`, `stock_count` (Kwasans) ; `restock_suggestions` (Elit)

**Logique.** Ajustements manuels (`adjustStock`), seuil de réapprovisionnement, historique des mouvements, badge « stock bas » sur la fiche, alertes, inventaire tournant.

**Fichiers.** `app/inventory/page.tsx`, `app/inventory/InventoryClient.tsx`, `app/actions/inventory.ts`.

**À vérifier.** Bornes sur `getInventoryMovements`, index sur `inventory_movements(business_id, created_at)`, et cohérence entre `products.stock_quantity` et `warehouse_stock` (double source de vérité).

### 5.5 Achats, fournisseurs et dettes — socle

**Logique.**
- `savePurchase` crée l'achat et ses lignes, augmente le stock, écrit le mouvement et la transaction fournisseur, puis l'écriture comptable.
- `/dettes` liste ce que le commerce doit, et aussi les crédits clients.
- `recordDebtPayment` enregistre un règlement.

**Fichiers.** `app/purchases/page.tsx`, `components/NewPurchaseForm.tsx`, `app/actions/purchases.ts`, `app/suppliers/page.tsx`, `app/actions/suppliers.ts`, `app/dettes/page.tsx` (environ 62 Ko), `app/actions/debts.ts`.

**À vérifier.**
- `savePurchase` : boucle par article comme pour la vente.
- `/dettes` : tout est-il chargé côté client puis filtré en JavaScript ?
- Le bouton « Relancer » client n'apparaît qu'avec `receivable_reminders`.

### 5.6 Dépenses — `expense_scopes` (socle) ; `custom_expense_categories`, `recurring_expenses`, `receipt_photo` (Kwasans)

**Logique.** Chaque dépense est marquée **commerce** ou **maison** (`lib/expenseScope.ts`). Seules les dépenses du commerce entrent dans le profit. Une dépense payée génère une écriture.

**Fichiers.** `components/ExpensesPage.tsx` (environ 54 Ko), `app/actions/expenses.ts`.

**Points suspects.**
- `cleanupDeletedExpenses` boucle sur les dépenses supprimées puis sur leurs écritures, avec des `await` imbriqués (N+1).
- `getExpenses` : vérifier les bornes de date.

### 5.7 Créances et crédit client — `receivables`, `customer_credit_history` (socle) ; `receivable_reminders`, `credit_limit` (Kwasans) ; `customer_reliability_score`, `auto_reminders` (Elit)

**Logique.** Une vente à crédit crée une créance, lue dans la vue `v_receivables`. On peut :
- poser une échéance ;
- enregistrer un remboursement partiel (`sale_payments`) ;
- marquer payé ;
- préparer une relance WhatsApp (Kwasans : `assertFeature('receivable_reminders')` côté serveur, et bouton masqué hors offre).

**Fichiers.** `app/creances/page.tsx`, `components/receivables/ReceivablesPanel.tsx`, `app/actions/receivables.ts`, `app/customers/page.tsx` (environ 64 Ko), `app/actions/customers.ts`.

**Points suspects.**
- `v_receivables` est relue par le tableau de bord, le pilotage (4 fois) et le cron quotidien : vérifier son plan d'exécution (`EXPLAIN ANALYZE`) et ses index.
- `getCustomers` n'a **pas de limite** : à paginer ou à rendre cherchable côté serveur.
- `receivables.ts` contient deux `select('*')`.

### 5.8 Tableaux de bord par offre — `basic_dashboard` (socle) ; `advanced_dashboard` (Kwasans) ; `advanced_analytics` (Elit)

**Logique.** `getDashboardCore` lance environ 15 requêtes en parallèle pour la période et la période de comparaison : ventes, lignes, dépenses, achats, produits, alertes de stock, créances, nombre de clients, boutique, membres. `getDashboardModules` (18 requêtes) ajoute les modules propres à l'offre. `lib/dashboardLevel.ts` choisit Esansyel, Kwasans ou Elit, et chaque module n'est chargé que si l'offre a la fonctionnalité correspondante.

**Fichiers.** `app/dashboard/page.tsx`, `app/actions/dashboard.ts` (environ 44 Ko), `components/dashboard/useDashboard.ts`, `components/dashboard/esansyel|kwasans|elit/*Dashboard.tsx`, `components/dashboard/shared/*`, `components/dashboard/narrative.ts`, `components/dashboard/forecast.ts`, `app/actions/ai.ts` (`getDashboardV2Action`).

**À vérifier.**
- Les modules d'une offre supérieure ne doivent jamais être **requêtés** (pas seulement masqués) quand l'offre ne les couvre pas.
- `sale_items` jointe à `sales!inner` avec filtre de date sur la table jointe : vérifier l'index et le plan.
- `products` est chargée en entier pour le tableau de bord.
- Les graphiques `recharts` doivent être chargés à la demande.
- Le tableau de bord est-il recalculé à chaque changement d'onglet ?

### 5.9 Pilotage — `health_score`, `month_comparison`, `weekly_whatsapp_report` (Kwasans) ; `credit_export`, `auto_recommendations` (Elit)

**Logique.** Note de santé sur quatre piliers (`lib/healthScore.ts`, instantanés dans `financial_health_snapshots`), comparaison avec le mois précédent (`v_monthly_kpis`), conseils (`lib/insights.ts`), rapport hebdomadaire WhatsApp, dossier de crédit pour une banque ou une institution de microfinance. `getPilotageBundle` regroupe le tout.

**Fichiers.** `app/actions/pilotage.ts` (environ 30 Ko, 4 `select('*')`, 6 `Promise.all`), `lib/whatsappReport.ts`, `app/rapports/credit/page.tsx`, `components/credit/CreditFileReport.tsx`.

**À vérifier.**
- `getPilotageBundle` refait-il des lectures déjà faites par `getDashboardCore` sur le même écran ?
- Les instantanés de santé sont-ils recalculés à chaque visite plutôt qu'une fois par jour ?

### 5.10 Rentabilité et marge — `product_profitability`, `margin_calculator`, `price_simulator` (Kwasans) ; `ai_price_recommendations` (Elit)

**Logique.** Classement des produits par marge réelle (`v_product_profitability`), marge d'une fiche (`lib/margin.ts`, prix de revient + frais), simulation d'un nouveau prix. Côté serveur, chaque action appelle son `assertFeature`.

**Fichiers.** `app/rentabilite/page.tsx`, `components/profitability/ProfitabilityTable.tsx`, `app/actions/profitability.ts`, `lib/margin.ts`.

**À vérifier.** Coût de `v_product_profitability` sur tout l'historique, et présence d'un filtre de période.

### 5.11 Objectifs mensuels — `monthly_goals` (Kwasans)

**Logique.** Un objectif de chiffre d'affaires ou de profit par mois (`business_goals`), progression lue dans `v_monthly_kpis`.

**Fichiers.** `app/actions/goals.ts`, `components/goals/*`, `components/dashboard/shared/GoalProgress.tsx`.

### 5.12 Rapports et comptabilité — `monthly_reports`, `report_export`, `advanced_reports` (Kwasans)

**Logique.** `getReportsDataAction` lit ventes, dépenses et achats de la période en parallèle (bon point), et aussi tous les produits et toutes les transactions de crédit **sans période**. Les états financiers (résultat, bilan, flux de trésorerie, capitaux propres) sont calculés depuis le journal (`journal_entry_lines`).

**Fichiers.** `app/rapports/page.tsx`, `app/rapports/comptabilite/page.tsx` (environ 70 Ko), `app/actions/reports.ts`, `app/actions/accounting.ts`, `app/actions/financialReporting.ts`, `lib/financialReporting.ts`, `components/reports/*`.

**Points suspects.**
- Le filtre `or(and(sale_date…),and(sale_date.is.null,created_at…))` empêche probablement l'usage d'un index simple : mesurer.
- `customer_transactions` et `products` sont lus sans borne dans le rapport.
- `accounting.ts` : `backfillAllJournalEntries` et `reconcileMissing*` bouclent vente par vente (`for (const s of sales)`) ; `retryPostingFailures` boucle sur les échecs. Vérifier qu'aucune n'est appelée sur un chemin d'écran.
- `getTrialBalance`, `getIncomeStatement`, `getBalanceSheet` agrègent-elles en JavaScript ? Le cache `invalidateFinancialCacheAction` existe : vérifier qu'il est réellement utilisé.

### 5.13 Taux de change — `fx_rate_of_day`, `rate_alerts` (Kwasans)

**Logique.** Récupération du taux USD→HTG, enregistrement par entreprise (`fn_record_exchange_rate`), alerte quand le taux bouge, recalcul optionnel des montants convertis.

**Fichiers.** `app/actions/exchangeRate.ts`, `components/pilotage/RateAlertBanner.tsx`, `lib/currency.ts`.

**Points suspects (probablement le pire N+1 de l'application).**
- `forceRefreshAndRecalculate` fait pour **chaque dépense en USD** une mise à jour, puis lit ses écritures, puis pour **chaque écriture** lit ses lignes, puis met à jour **chaque ligne**. Même chose pour **chaque vente en USD**. Des milliers de requêtes séquentielles : à remplacer par un `UPDATE … FROM` en une fonction SQL.
- Les deux `fetch` externes ont-ils un timeout ? Sont-ils mis en cache (même taux pour toutes les entreprises le même jour) ?
- Cette action respecte-t-elle la règle « le taux appliqué n'est jamais recalculé en silence » ?

### 5.14 Pilot AI — `ai_assistant` (Kwasans, 30 questions/mois) ; `ai_unlimited`, `ai_forecast`, `ai_daily_digest` (Elit)

**Logique.** Chat en streaming (`/api/ai/chat`) avec un contexte métier construit par `lib/pilotContext.ts`. Conversations et messages sauvegardés. Quota mensuel. La bulle Pilot est masquée sans `ai_assistant`.

**Fichiers.** `app/api/ai/chat/route.ts`, `lib/pilotContext.ts`, `app/actions/conversations.ts`, `hooks/useConversations.ts`, `hooks/useMessages.ts`, `components/pilot/PilotLauncher.tsx`, `components/pilot/PilotPanel.tsx`, `app/ai-assistant/page.tsx`, `lib/ai/credits.ts`.

**À vérifier.**
- Taille du contexte envoyé à chaque message : coût en jetons et en latence.
- Le contexte est-il reconstruit à chaque message plutôt qu'une fois par conversation ?
- Quota vérifié **avant** l'appel au modèle.
- `react-markdown` et `PilotPanel` chargés à la demande seulement.

### 5.15 Centre de documents — `documents` (socle) ; `document_templates`, `document_contracts`, `document_compliance`, `document_approvals`, `document_ai_extraction`, `document_health` (Kwasans) ; documents IA (Elit)

**Logique.** Dépôt (`/api/documents/upload`), classement par type, liens vers un client, fournisseur ou employé, versions, alertes d'expiration (cron), modèles remplis par variables, contrats, calendrier de conformité.

**Fichiers.** `app/documents/**`, `app/actions/documents*.ts`, `app/actions/documentCompliance.ts`, `app/api/documents/**`, `lib/documents/*`, `components/documents/*`.

**À vérifier.**
- Taille maximale d'envoi et compression côté client avant envoi en 3G.
- URL signées générées une par une en boucle.
- `getDocumentsOverview` et `getComplianceOverview` : bornes et index.

### 5.16 Boutique en ligne — `online_store` (Kwasans)

**Logique.** Vitrine publique `/store/[slug]` : catalogue, collections, fiche produit, panier, favoris, commande (`create_store_order` / `confirm_store_order` en `rpc`), paiement MonCash ou NatCash avec callbacks. Côté marchand : constructeur (`/boutique/builder`), commandes, avis, merchandising (lots, meilleures ventes), rédaction IA de fiches (`aiCopy`), retouche photo IA (`aiStudio`, fal), statistiques (`store_funnel`, `store_top_products`…). Sitemap et robots.

**Fichiers.** `app/store/[slug]/**`, `app/actions/store-public.ts`, `app/actions/store-content.ts`, `app/actions/storeBuilder.ts`, `app/actions/boutique.ts`, `app/actions/merchandising.ts`, `app/actions/aiCopy.ts`, `app/actions/aiStudio.ts`, `app/actions/storeInsights.ts`, `app/actions/reviews.ts`, `app/api/store/**`, `app/api/ai/enhance-image/**`, `lib/store*.ts` (dont `storeTheme.ts` et `storeContent.ts` à plus de 60 Ko), `components/store/**`, `app/boutique/**`.

**À vérifier.**
- **Rendu et cache des pages publiques** : ISR / `revalidate` ou rendu dynamique à chaque visite ? Ce sont les pages les plus visitées.
- Taille du JavaScript envoyé au client sur la vitrine : les gros fichiers `lib/store*.ts` sont-ils importés par des composants client ?
- `next/image` ou balises `img` brutes, et tailles servies.
- `getStoreProducts` et `getStoreFacets` : pagination et index.
- Les callbacks de paiement sont-ils idempotents et rapides ?

### 5.17 Payment Bridge (encaissement MonCash / NatCash)

**Logique.** Le téléphone du marchand, enregistré comme appareil (`merchant_devices`), lit les SMS de confirmation de paiement et les envoie à `/api/payment-bridge/receipts`. Le serveur les analyse (`parsers.ts`), les déduplique (`dedupe.ts`) et les rapproche des intentions de paiement ouvertes (`matching.ts`). Le marchand confirme, lie ou rejette depuis la boîte de réception (`/paiements`). Un battement de cœur surveille l'appareil. Un balayage fait expirer les intentions.

**Fichiers.** `lib/paymentBridge/*`, `app/actions/paymentBridge.ts`, `app/actions/paymentBridgePublic.ts`, `app/api/payment-bridge/**`, `components/paymentBridge/*`, `app/paiements/**`, `app/store/[slug]/paiement/**`.

**À vérifier.**
- Index sur `payment_intents` / `payment_receipts` utilisés par le rapprochement (montant, téléphone, fenêtre de temps).
- Fréquence de rafraîchissement de la boîte de réception (polling ?).
- `rateLimit.ts` : en mémoire ? Si oui, il ne tient pas sur plusieurs instances Vercel.

### 5.18 Abonnement, paiement de l'offre, parrainage, essai

**Logique.** Devis (`getCheckoutQuote`), paiement en attente, abonnement actif. Parrainage : codes, paliers, jours de fonctionnalité offerts (`grant_feature_days`), crédits d'upgrade (`mint_upgrade_credit`), quotas offerts (`add_quota_grant`). Essai gratuit (`lib/trial.ts`).

**Fichiers.** `app/pricing/page.tsx`, `app/checkout/page.tsx`, `app/actions/payments.ts`, `app/actions/referrals.ts`, `lib/referral.ts`, `app/parrainage/page.tsx`, `app/api/admin/approve/route.ts`.

**À vérifier.** `syncReferralMilestones` et `sweepReferralActivations` bouclent-ils par filleul ? Sont-ils appelés à l'ouverture d'un écran ?

### 5.19 Équipe, rôles, activité, sécurité — `employees`, `activity_log` (Kwasans) ; `multi_user_roles`, `activity_log_full` (Elit)

**Logique.** Membres de l'entreprise, invitations par courriel, fiches RH, rôles personnalisés et matrice de permissions, journal d'activité, sessions de connexion et révocation.

**Fichiers.** `app/employes/page.tsx` (environ 59 Ko), `app/actions/employees.ts`, `app/actions/hr-employees.ts`, `app/actions/invitations.ts`, `app/roles/page.tsx`, `app/actions/rbac.ts`, `lib/rbac.ts`, `app/activity/page.tsx`, `lib/activityLog.ts`, `app/security/page.tsx`, `app/actions/security.ts`.

**À vérifier.**
- `hasPermission` est-il appelé à chaque action serveur avec une requête en base ? Si oui, il faut le mettre en cache par requête.
- `logActivity` est-il attendu (`await`) sur le chemin d'une vente ? Il devrait être « tirer et oublier ».
- Le journal d'activité est-il paginé ?

### 5.20 Plusieurs entreprises — `multi_stores`, `multi_store_reports` (Elit, 3 boutiques)

**Logique.** Créer, archiver, dupliquer ou changer l'entreprise active. Rapports consolidés.

**Fichiers.** `app/entreprises/page.tsx`, `app/actions/company.ts`, `app/actions/stores.ts`, `components/CompanySwitcher.tsx`, `components/StoreSwitcher.tsx`.

**À vérifier.** Le changement d'entreprise vide-t-il proprement les caches (TanStack Query, contexte) sans tout recharger deux fois ?

### 5.21 Notifications et tâches planifiées

**Logique.** Cloche de notifications (non lues, tout marquer lu, préférences). Cron quotidien : créances en retard, alertes de stock bas par entreprise, expiration des documents, activations de parrainage, demandes d'avis, balayage du Payment Bridge, travaux d'images IA bloqués. Chaque balayage est isolé par `run()` pour qu'un échec n'arrête pas les autres. Cron hebdomadaire : résumé par courriel ou WhatsApp.

**Fichiers.** `components/NotificationBell.tsx`, `app/notifications/page.tsx`, `app/actions/notifications.ts`, `lib/notify.ts`, `app/api/cron/daily/route.ts`, `app/api/cron/weekly-digest/route.ts`, `lib/cronAuth.ts`, `lib/email.ts`, `lib/sendEmail.ts`.

**Points suspects.**
- Le cron quotidien boucle **sur chaque entreprise** (`for (const biz of businesses)`) et lit ses produits une par une. Avec des centaines d'entreprises, il dépassera la durée maximale d'une fonction Vercel. À faire en une requête SQL groupée, ou par lots en parallèle limité.
- Les sept balayages s'exécutent **l'un après l'autre** (`await run(...)` successifs) alors qu'ils sont indépendants. Évaluer un `Promise.allSettled`, en gardant en série seulement ceux qui touchent à l'argent (Payment Bridge).
- La cloche interroge-t-elle `getUnreadCount` par polling ? À quelle fréquence ?

### 5.22 Sauvegarde, export, suppression de compte — `data_export` (socle)

**Logique.** `collectCompanyData` lit toutes les tables de l'entreprise et crée une sauvegarde téléchargeable. Restauration par `/api/backup/restore`. `exportUserData` et `deleteAccount` dans `settings.ts`.

**Fichiers.** `app/actions/backup.ts` (11 `select('*')`), `app/backup/page.tsx`, `app/api/backup/**`, `app/actions/settings.ts` (9 `select('*')`).

**À vérifier.**
- Tout est chargé en mémoire d'un coup : limite mémoire et durée Vercel pour une entreprise de plusieurs années. Évaluer un export par morceaux (`range`) ou en flux.
- `deleteAccount` boucle-t-il table par table en série ?

## 6. Format du rapport attendu

Pour le module audité, réponds exactement avec ce plan :

1. **Écarts logique ↔ code** : ce que ma description dit et que le code ne fait pas, ou l'inverse.
2. **Points suspects** : pour chacun, **confirmé** ou **infirmé**, avec la preuve (`fichier:ligne`).
3. **Problèmes trouvés**, dans un tableau trié du plus grave au moins grave :

| Gravité | Fichier:ligne | Problème | Impact estimé (requêtes, ms, Ko, re-rendus) | Correction proposée |
|---|---|---|---|---|

   Gravité : **Critique** (bloque une vente, dépasse un timeout, fuite entre entreprises), **Élevée** (N+1, requête sans borne sur une grosse table), **Moyenne** (sur-chargement, re-rendus), **Faible** (micro-optimisation).

4. **Index SQL proposés** : `CREATE INDEX CONCURRENTLY …`, avec la requête qu'ils servent.
5. **Correctifs prêts à appliquer** pour les problèmes Critiques et Élevés seulement : un diff par fichier, qui respecte la section 3.
6. **Ce que tu n'as pas pu vérifier** (fichier absent, dépendance à la base réelle) et comment le mesurer : `EXPLAIN ANALYZE`, onglet Réseau, React Profiler, `next build` avec analyse du bundle.

Ne propose rien qui verrouille le socle, contourne `assertFeature`, retire le filtre `business_id` ou change un montant enregistré.
