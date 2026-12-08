# Prompt — Refonte UI et structure de ProfitPilot

> **Comment s'en servir.** Colle tout ce qui suit la ligne `=== PROMPT ===` dans ton outil (Copilot Agent, Claude Code, Cursor…), ouvert sur `D:\Profitpilot`.
> Joins aussi les images du dossier `docs/references-design/` : ce sont des captures de la vidéo de référence. Elles sont floues (la vidéo fait 334 px de large), mais elles montrent la composition.
> Travaille **par étapes** (section 9) : un écran à la fois, avec une capture avant/après à chaque étape.

=== PROMPT ===

## 1. Ce que je veux

Refais l'interface de **ProfitPilot** dans le style des applications SaaS de la génération 2025-2026 que je te montre en référence. Quatre apps y apparaissent :
- **Veesa** : gestion de stock et de ventes ;
- **Spiky** : CRM avec rapports ;
- **murmura** : planification de contenus ;
- **Famy** : équipe et tâches.

Elles partagent le même langage : des **cartes blanches flottantes sur un fond clair légèrement teinté**, des **pilules partout**, un **seul vert d'action**, des **chiffres énormes et lisibles**, des graphiques **doux et peu chargés**, et beaucoup d'air.

Je veux ce niveau de finition et cette structure, **adaptés à ProfitPilot** : une app de gestion pour petits commerçants haïtiens, utilisée surtout **sur téléphone Android d'entrée de gamme**, souvent **en 3G ou hors ligne**, en **français et en kreyòl**.

**Ne touche à aucune logique métier.** Les actions serveur, les calculs, le gating par offre et le hors-ligne restent tels quels. Tu changes la présentation : composants, mise en page, tokens de design, hiérarchie des écrans.

## 2. Le langage visuel des références (à reproduire)

### 2.1 Fond et surfaces
- **Fond d'application** : blanc cassé avec un très léger dégradé vert sauge en haut à gauche, qui s'éteint vers un ivoire chaud en bas à droite (murmura, Veesa). Jamais de blanc pur plein écran, jamais de gris froid.
- **Cartes** : blanches, **coins très arrondis (20 à 24 px)**, sans bordure ou avec une bordure de 1 px à peine visible, et une **ombre très diffuse** (grand flou, faible opacité, légèrement teintée). Les cartes « flottent » avec 12 à 16 px d'écart entre elles.
- **Carte vedette sombre** (murmura, « 19 h 34 min ») : une seule par écran au maximum. Fond marine presque noir, photo à gauche, gros chiffre blanc, pastille de statut jaune, bouton rond flèche ↗ en bas à droite. Elle sert à **la chose la plus importante du moment**.

### 2.2 Barre du haut
- À gauche : **logo dans un carré arrondi** + nom de l'entreprise, avec le secteur en petit dessous.
- Au centre : **onglets en pilule** (segmented control). L'onglet actif est une **pilule pleine foncée** avec le texte blanc, les autres sont du texte simple (« Overview · Sales · Stock health »).
- À droite : **champ de recherche en pilule** avec le raccourci `⌘K`, **boutons ronds** pour l'aide et les notifications (avec une pastille de compteur), un **bouton principal « + New » en pilule verte**, puis une **puce utilisateur** (avatar + nom + rôle + chevron).

### 2.3 Navigation latérale
- **Rail d'icônes flottant** (Veesa, murmura) : une colonne verticale en pilule, détachée du bord, icônes seules. L'élément actif est un **carré arrondi vert plein** avec l'icône blanche. Des pastilles rouges de compteur sont posées sur certaines icônes. Une infobulle sombre donne le nom au survol.
- **Variante avec libellés** (Spiky, Famy) : sélecteur d'espace de travail en haut, sections titrées, compteurs alignés à droite, une **carte d'usage** en bas (« 70 % utilisé » avec barre de progression, comme un quota), puis la carte profil.

### 2.4 En-tête de page
- Petite ligne de contexte **au-dessus** du titre (« Build a report from your numbers »), puis le **titre** grand et gras.
- À droite du titre : **filtres de période en pilules** (« 30 jours · 90 jours · Cette année »), puis le bouton d'action secondaire (« Exporter CSV ») en pilule.
- Sur l'accueil : une **salutation personnelle** (« Welcome back, Imani! », « Afternoon, Camila »), une **puce de date** avec un point vert, une phrase qui résume la journée, et deux boutons pilule (principal vert + secondaire blanc).

### 2.5 Cartes KPI
- Libellé en petit en haut à gauche, **pastille d'icône ronde colorée** en haut à droite.
- **Gros chiffre** (32 px et plus), suivi d'une **puce de variation** verte (↑ +12 %) ou rouge (↓).
- Une **sparkline** fine en bas à droite, ou une ligne de contexte (« sur 30 jours »).
- Variante compacte (murmura) : une icône ronde + chiffre + libellé sur deux lignes, alignés en rangée dans l'en-tête.

### 2.6 Graphiques
- **Barres groupées douces** (Veesa « Inventory statistics ») : barres claires et fines, avec la série importante en accent. Légende en **points colorés + texte** au-dessus à droite, sélecteur « Monthly ⌄ » en pilule, bouton rond ↗ pour agrandir.
- **Infobulle** : petite carte blanche (ou sombre chez Spiky) avec le mois en titre, une ligne par série (point de couleur, libellé, valeur alignée à droite).
- **Jauge semi-circulaire hachurée** (Veesa « Sales overview », 69,8 %) : arc fait de fines rayures vertes, partie restante en gris, gros pourcentage au centre, deux chiffres sous la jauge.
- **Courbe en aire** à remplissage dégradé très léger (Veesa « Revenue by channel »).
- **Barres empilées pastel** (Spiky) : vert sauge, bleu poudre, pêche, jaune pâle, avec la barre survolée qui passe en couleurs saturées.
- Axes discrets, grilles très claires ou absentes, aucun cadre autour du graphique.

### 2.7 Listes et classements
- **Classement numéroté** (Veesa « Sales by state ») : rang dans un cercle (le n° 1 en vert plein), nom en gras, sous-ligne grise (« 8 commandes · 22 % »), montant à droite, **fine barre de progression** sous chaque ligne.
- **Liste d'actions à valider** (murmura « Needs you ») : vignette, titre sur une ligne, sous-ligne qui dit qui et quoi, puis deux boutons pilule « ✓ Approuver » (vert plein) et « Revoir » (contour). Un compteur rouge sur le titre de la carte, « Voir tout » en bas.

### 2.8 Catalogue
- Rangée de **filtres en puces** avec compteur (« All 32 · Treat 2 · Moisturize 4 »), puis « Stock bas seulement » et une recherche « Nom, SKU ou code-barres ».
- **Grille de cartes produit** : photo sur fond doux qui remplit le haut de la carte, **badge d'état posé sur la photo** (« Running low » en jaune, « Out of stock » en rouge), nom, prix, stock.
- Bandeau de résumé au-dessus de la grille : 3 ou 4 mini-statistiques (« Unités en stock », « Valeur du stock », « Stock bas »).

### 2.9 Équipe et tâches (Famy)
- **Carte membre** : avatar rond avec point de statut, nom, rôle, **puce de service** (« Design »), deux chiffres côte à côte (« 1 tâche ouverte · 39 terminées »), **barre de charge**, deux boutons pilule (« Message » contour + « Profil » plein).
- **Kanban** : colonnes avec titre, point coloré et compteur. Cartes avec **puces d'étiquette pastel** (« Backend », « Design ») et une priorité (« ⚑ High »), un titre, une barre de progression, une échéance (« dans 3 jours »), un nombre de commentaires et des avatars empilés.
- Filtres de vue en pilules (« Tous · Moi · Haute priorité »).

### 2.10 Panneau de configuration (Spiky « Report »)
- Graphique à gauche. À droite, un **panneau latéral « Insights »** : source de données, métrique, regroupement et segmentation, chacun dans une liste déroulante en pilule avec icône, et des cases à cocher. Boutons « Enregistrer » et « Exporter » en haut à droite.

### 2.11 Typographie et détails
- Une seule famille sans-serif géométrique et neutre. Titres et chiffres en semi-gras ou gras, **chiffres tabulaires**.
- Petites capitales grises pour les libellés de section.
- Icônes au trait fin (Lucide), 16 à 20 px.
- Micro-interactions sobres : survol qui soulève légèrement la carte, onglets qui glissent, tooltip qui suit le curseur.

## 3. Ce qu'il faut garder de ProfitPilot (non négociable)

- **Palette existante** (`theme.config.ts`), qui colle déjà aux références :
  - **marine `#001F3F`** pour la structure (pilule d'onglet active, carte vedette, texte principal) ;
  - **émeraude `#50C878`** pour l'action principale et l'argent qui entre (bouton « + Nouvelle vente », élément actif du rail, n° 1 du classement) ;
  - `success #0B7F54`, `warning #B45309` (stock bas, échéance), `danger #B23A2F` (créance en retard, perte), `info #1D4ED8`, neutres teintés marine.
  - **Une couleur = une fonction.** Un stock bas n'est jamais rouge. Une seule surface d'accent pleine par écran.
- **Police Inter**, deux graisses (400 et 600), 700 réservé au montant héro, **chiffres tabulaires** (classe `.amount`), plancher à 12 px.
- **Cibles tactiles d'au moins 48 px**, contraste AA (4,5:1 pour le texte).
- **Bilingue** : chaque texte passe par `t({ fr, ht })`. Prévois que le kreyòl est souvent 20 à 30 % plus long que l'anglais des références.
- **Aucune donnée fictive** à l'écran (constitution §10). Les états vides sont de vrais états vides, avec une action.
- **Gating par offre** : chaque offre n'affiche que ce qu'elle couvre (`LOCKED_FEATURES_VISIBLE = false`, `useShowsFeature()`, `usePlanSections()` dans `components/PlanLock.tsx`). Un module hors offre **n'est pas rendu** : pas de carte grisée, pas de cadenas.
- **Composants existants à faire évoluer, pas à dupliquer** : `components/ds/*` (`Card`, `Section`, `ScreenHeader`, `Money`, `Delta`, `Button`, `Badge`, `FilterPill`, `Stat`, `StatRow`, `BottomSheet`, `PeriodBars`, `PaymentPicker`, `Switch`, `EmptyState`), `components/dashboard/shared/*`, `components/AppShell.tsx`, `components/BottomBar.tsx`, `components/Sidebar.tsx`, `components/nav.tsx`.
- **Photos produits** : la bibliothèque `public/bibliotheque/*.webp` (`lib/productLibrary.ts`) fournit les visuels des cartes produit et des tuiles de vente rapide.

### Amendements à la constitution visuelle

Les références demandent quelques écarts. Écris-les **d'abord** dans `CONSTITUTION_VISUELLE.md`, `theme.config.ts` et `tailwind.config.ts`, avec la justification, avant de toucher un écran :

| Règle actuelle | Nouvelle règle | Pourquoi |
|---|---|---|
| Rayons 12 / 8 / pilule | **20** (cartes), **14** (champs, tuiles), **pilule** (boutons, onglets, puces, filtres) | La douceur des références vient surtout des grands rayons et des pilules |
| Fond uni | **Dégradé sauge → ivoire** très léger, réservé au fond de l'app | Profondeur sans bruit |
| Deux ombres | **Une ombre « flottante »** large et diffuse teintée marine, plus l'ombre de survol | Effet de cartes posées |
| Pas de surface sombre | **Une carte vedette marine** maximum par écran | Le point focal de murmura |
| Couleurs de graphique non définies | **Palette de séries pastel** dérivée des tokens (sauge, bleu poudre, pêche, sable) + l'accent pour la série principale | Barres empilées lisibles et calmes |

Tout le reste de la constitution reste en vigueur : graisses, tailles, couleur-fonction, cibles.

## 4. Contraintes de performance (téléphones bon marché, 3G)

- **Pas de `backdrop-filter` / flou** sur les cartes ni sur les barres. Le verre dépoli des références se simule avec un fond blanc à 92-96 % d'opacité.
- Le dégradé de fond est un **dégradé CSS**, jamais une image.
- Ombres : **une seule couche** de `box-shadow` par carte.
- Graphiques : réutilise `recharts` ou les composants SVG maison (`PeriodBars`), **chargés à la demande** (`next/dynamic`). Jauge et sparklines en **SVG pur**, sans librairie.
- Animations : `transform` et `opacity` uniquement, 150 à 250 ms, et désactivées si `prefers-reduced-motion`.
- Images : `loading="lazy"`, tailles fixées pour éviter les sauts de mise en page, WebP.
- L'écran de **vente rapide** reste utilisable hors ligne et doit s'afficher en moins d'une seconde après le chargement de l'app.

## 5. Structure : du bureau des références au téléphone de ProfitPilot

Les références sont des écrans de bureau. ProfitPilot est **mobile d'abord**. Applique cette correspondance :

| Élément des références | Téléphone (< 768 px) | Tablette et ordinateur (≥ 1024 px) |
|---|---|---|
| Rail d'icônes flottant | `BottomBar` en pilule flottante, avec un bouton central rond vert « + Vann » | Rail flottant à gauche, élément actif vert plein, compteurs en pastille |
| Onglets en pilule de la barre du haut | Segmented control **défilant horizontalement** sous le titre | Au centre de la barre du haut |
| Recherche ⌘K | Icône loupe qui ouvre une recherche plein écran | Champ pilule avec raccourci |
| Bouton « + New » | Bouton central de la `BottomBar` | Pilule verte dans la barre du haut |
| Grille de KPI | **Carrousel horizontal** de cartes KPI (accroche au bord), ou grille 2 × 2 | Rangée de 3 ou 4 cartes |
| Graphique + panneau latéral | Graphique pleine largeur, panneau en `BottomSheet` | Côte à côte |
| Kanban | Colonnes défilant horizontalement, une colonne visible et demie | Colonnes côte à côte |
| Puce utilisateur | Avatar seul dans la barre du haut | Avatar + nom + rôle |

## 6. Les écrans de ProfitPilot, redessinés

Pour chaque écran : la structure attendue et la référence dont elle s'inspire. Les modules entre crochets n'apparaissent que si l'offre les couvre.

### 6.1 Accueil (`/dashboard`, `components/dashboard/*`) — réf. Veesa « Welcome back » + murmura « Afternoon »
1. **Salutation** : « Bonjou, Marie » / « Bonjour, Marie », puce de date, une phrase de résumé (« 3 créances arrivent à échéance cette semaine, 2 produits en stock bas »), puis les boutons « + Nouvelle vente » (vert) et « Ajouter une dépense » (blanc).
2. **Cartes KPI** : Ventes du jour, Profit, Argent en caisse, Créances. Chaque carte porte sa pastille d'icône, son gros chiffre en HTG, sa puce de variation et sa sparkline.
3. **Carte vedette marine** : la chose la plus urgente (créance la plus en retard, objectif du mois, rupture imminente), avec la photo du produit issue de la bibliothèque quand c'est pertinent, et le bouton ↗.
4. **Graphique ventes et dépenses** en barres groupées douces, sélecteur « Mensuel ⌄ », infobulle.
5. **[`monthly_goals`] Jauge hachurée** de l'objectif du mois (69,8 % style Veesa).
6. **Meilleurs produits** en classement numéroté avec barre.
7. **« À faire »** dans le style « Needs you » de murmura : créances à relancer [`receivable_reminders`], commandes boutique à confirmer [`online_store`], paiements MonCash à rapprocher. Chaque ligne a deux boutons pilule.

Les trois tableaux de bord (Esansyel, Kwasans, Elit) gardent **la même charpente** ; seuls les modules couverts par l'offre s'ajoutent.

### 6.2 Vente rapide (`components/sales/QuickSaleForm.tsx`)
- Grille de **tuiles produit** façon cartes catalogue : photo de la bibliothèque en haut (coins 14 px), nom, prix, badge de stock sur la photo.
- Panier en `BottomSheet` qui remonte depuis le bas, total en montant héro, `PaymentPicker` en pilules (Kach, MonCash, NatCash, Kredi), et le grand bouton vert « Konfime vann nan ».
- Cet écran garde **zéro graphique et zéro animation lourde**.

### 6.3 Produits (`app/products/ProductsClient.tsx`) — réf. Veesa « Catalog »
- Bandeau de mini-stats (nombre de produits, valeur du stock, stock bas).
- Filtres en puces avec compteur par catégorie, puce « Stock bas seulement », recherche « Nom, code-barres ».
- **Grille de cartes produit** avec photo pleine largeur, badge « Stock bas » (warning) ou « Rupture » (danger) sur la photo, prix, marge [`margin_calculator`].
- La fiche produit s'ouvre en `BottomSheet` (téléphone) ou en panneau latéral (ordinateur).

### 6.4 Ventes (`app/sales/page.tsx`) — réf. Veesa « Sales »
- En-tête avec sous-titre, filtres de période en pilules, « Exporter ».
- 4 cartes KPI : chiffre d'affaires, nombre de ventes, panier moyen, articles vendus.
- Courbe en aire « Ventes par moyen de paiement » (espèces, MonCash, NatCash, crédit).
- Classement numéroté « Meilleurs clients » ou « Meilleurs produits » avec barres.
- Historique des ventes en liste de cartes (téléphone) ou tableau aéré (ordinateur).

### 6.5 Stock (`app/inventory/*`) — réf. Veesa « Stock health »
- Graphique « Entrées / sorties / valeur du stock » en barres groupées, avec l'infobulle « Oct : entrées 6 232 · sorties 4 732 · valeur 32 041 ».
- Liste des produits à réapprovisionner, triée par urgence, avec un badge warning.

### 6.6 Créances et clients (`app/creances`, `app/customers`, `components/receivables/*`)
- Cartes KPI : total dû, en retard, remboursé ce mois.
- Liste « À relancer » façon « Needs you » : avatar initiales, nom, montant et retard, puis les boutons « Relancer sur WhatsApp » [`receivable_reminders`] et « Encaisser ».
- Fiche client en panneau : historique en frise, limite de crédit [`credit_limit`] en barre de charge façon Famy.

### 6.7 Rapports (`app/rapports/*`) — réf. Spiky « Report » + Veesa « Reports »
- En-tête « Construisez un rapport à partir de vos chiffres », période en pilules, « Exporter CSV » [`report_export`].
- Rangée de KPI avec sparklines.
- [`advanced_reports`] Graphique à barres empilées pastel avec **panneau latéral « Insights »** (métrique, regroupement, période) en `BottomSheet` sur téléphone.

### 6.8 Équipe (`app/employes`, `app/roles`) [`employees`] — réf. Famy « Team »
- Filtres de rôle en pilules (Tous · Caissiers · Gérants…).
- **Cartes membre** : avatar, rôle en puce, ventes du jour, écart de caisse, barre d'activité, boutons « Message » et « Profil ».

### 6.9 Commandes de la boutique (`app/boutique/commandes`) [`online_store`] — réf. Famy « Tasks »
- **Kanban** : Nouvelle → Confirmée → Préparée → Livrée, avec compteur par colonne.
- Cartes : n° de commande, client, montant, puce de moyen de paiement, échéance de livraison, photos produit empilées.
- Glisser-déposer sur ordinateur ; sur téléphone, menu « Déplacer vers… ».

### 6.10 Échéances (créances et documents) — réf. murmura « Publishing calendar »
- Vue semaine avec mini-calendrier mensuel à droite (ordinateur), ou liste groupée par jour (téléphone).
- Puces colorées par type : créance (danger si en retard, warning si proche), document qui expire, paiement fournisseur.

### 6.11 Pilot AI (`components/pilot/*`) [`ai_assistant`]
- Lanceur rond flottant. Le panneau s'ouvre en feuille, les suggestions sont en puces, et la réponse importante est mise en carte vedette marine.

### 6.12 Coquille de l'app (`components/AppShell.tsx`, `BottomBar.tsx`, `Sidebar.tsx`, `nav.tsx`, `app/plus/page.tsx`)
- Barre du haut, rail ou barre du bas selon la section 5.
- La page « Plis » devient une **grille de tuiles** (icône dans un carré arrondi, libellé, compteur éventuel), filtrée par `usePlanSections()`.
- Carte d'usage en bas du rail (ordinateur) : l'offre actuelle et un quota utile (« 32 / 50 produits » en Esansyel), avec un lien « Mon abonnement ».

## 7. États à concevoir pour chaque écran

Chargement (squelettes aux formes des vraies cartes, pas de spinner plein écran), vide (illustration simple + action), erreur (message humain + réessayer), **hors ligne** (bandeau discret « San rezo — vant yo ap sove sou telefòn nan »), mode sombre (fond marine profond, cartes un cran plus claires, même accent).

## 8. Ce qu'il ne faut PAS reprendre des références

- Les données et libellés en anglais (États américains, « Deals », « Moisturize »…) : tout est remplacé par le vrai métier de ProfitPilot.
- Les gris neutres froids et le noir pur : les neutres restent teintés marine.
- La densité d'information des écrans de bureau sur téléphone : un écran de téléphone = **une question, une réponse principale**.
- Le verre dépoli et les flous (performance).
- Les violets, roses et bleus vifs de Famy : le bleu `info` reste réservé à l'information non actionnable.

## 9. Méthode de travail

1. **Audit court** : liste les composants actuels et les écrans concernés, et indique pour chacun ce qui change.
2. **Fondations** : amende `CONSTITUTION_VISUELLE.md`, `theme.config.ts` et `tailwind.config.ts` (rayons, ombre flottante, dégradé de fond, palette de séries). Fais évoluer `components/ds/*` : `Card`, `Button` en pilule, `FilterPill`, `Badge`, `Stat` → carte KPI avec pastille d'icône, puce de variation et sparkline. Crée `SegmentedTabs`, `RankList`, `ActionList`, `HeroCard`, `RadialGauge`, `Sparkline`, `KanbanColumn`, `MemberCard`.
3. **Coquille** : `AppShell`, `BottomBar`, `Sidebar`/rail, barre du haut.
4. **Écrans**, dans cet ordre : Accueil → Vente rapide → Produits → Ventes → Créances → Stock → Rapports → Plis → Équipe → Commandes boutique → Échéances.
5. **Après chaque écran** : `npm run build` sans erreur, capture à **360 × 800** (téléphone) et **1440 × 900** (ordinateur), vérification des contrastes, test avec les trois offres via `PlanPreviewSwitcher`, et passage en kreyòl pour repérer les textes qui débordent.

**Livrables à chaque étape** : le diff, les captures avant/après, et la liste des écarts à la constitution avec leur justification.
