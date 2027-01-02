# ProfitPilot — Design Bible

> Source unique de vérité pour le design system ProfitPilot. Toute déviation nécessite une justification écrite dans la PR.

## 1. Fondations (Tokens)

### Couleurs (60/30/10)

| Rôle | Token | Valeur | Usage |
|------|-------|--------|-------|
| Structure | `primary` | `#001F3F` | Texte, titres, navigation, en-têtes |
| Accent | `accent` | `#50C878` | Action principale, boutons principaux |
| Succès | `success` | `#0B7F54` | Confirmation, objectif atteint |
| Alerte | `warning` | `#B45309` | Échéance qui approche |
| Danger | `danger` | `#B23A2F` | Créance en retard, erreur |
| Info | `info` | `#1D4ED8` | Information non actionnable |
| Neutre | `muted` | `#5B6B7C` | Texte secondaire (AA sur blanc) |
| Bordure | `border` | `#DCE3EA` | Contours boutons/champs |
| Surface | `surface` | `#FFFFFF` | Cartes |
| Fond | `bg` | `#F5F7F4` + dégradés | Fond d'écran |
| Lime | `lime` | `#D6F25C` | Accents sur fond sombre |

**Fond d'écran** : `radial-gradient(1000px 700px at 4% 0%, #DDEEE3, transparent 62%), radial-gradient(900px 760px at 100% 100%, #FAF4E4, transparent 60%), #F5F7F4`

**Mobile** : rayons 440×380 px et 420×440 px.

### Catégories de modules (tuile : fond clair + icône foncée)

| Catégorie | Couleur fond | Couleur icône |
|-----------|-------------|---------------|
| Tableau de bord | — | Vert |
| Ventes | Bleu | — |
| Clients | Orange | — |
| Produits | Violet `#6D28D9` | — |
| Achats | Rose `#BE185D` | — |
| Inventaire | Sarcelle `#0F766E` | — |
| Finances | `#FDF0DF` | `#B45309` |
| Boutique en ligne | `#E4EBFB` | `#1D4ED8` |
| Analyse | `#F1E8FD` | `#6D28D9` |
| Organisation | `#DDF3F0` | `#0F766E` |
| Réglages | `#EEF2F6` | `#3D4F63` |

### Typographie (Inter uniquement)

| Rôle | Desktop | Mobile |
|------|---------|--------|
| Titre d'écran (h1) | 32px, 600, −0.8px | 26-28px, 700, −0.8px |
| Grand chiffre vedette | 38px, 700 | 38px, 700, −1.2px |
| Chiffre carte KPI | 21-24px, 600-700, −0.5px | 21px, 700 |
| Titre de carte | 15.5px, 600, −0.2px | 15.5px, 700 |
| Texte courant | 13.5-14px, 500 | 13-14px |
| Texte secondaire | 12-13px, muted | 11.5-12.5px, muted |
| Libellé section menu | 11px, 600, majuscules, 0.1em | idem |
| Unité montant | 11.5-13px, 600, muted | idem |

### Espacements, rayons, ombres

- **Grille** : multiples de 4px. Desktop : marge 24px, écart cartes 28px. Mobile : marge latérale 16px, écart cartes 20px, cartes 358px ou 2×(169-173px).
- **Rayons** : cartes 20-24px, panneaux/feuilles 24-28px (haut seulement mobile), tuiles 16px, tuiles icône 10-13px, boutons/pastilles = pilule (999px).
- **Ombres** : carte `0 12px 32px rgba(0,31,63,.07)` ; carte mobile `0 1px 2px rgba(20,45,30,.05), 0 10px 26px rgba(20,45,30,.06)` + contour 1px rgba(20,45,30,.05) ; panneau flottant `0 30px 70px rgba(0,31,63,.24)` ; carte vedette sombre `0 14px 30px rgba(11,35,64,.22)`.
- **Cibles tactiles** : 44×44px minimum (boutons ronds en-tête 44-48px).

### Icônes

- Icônes au trait (Lucide), 24×24 de base, trait 2px, extrémités arrondies, affichées 13-21px. Jamais d'emoji.
- Icône dans tuile : carré arrondi 32-44px ou rond, fond clair catégorie, icône couleur foncée.
- Produits : vignettes dessinées, `object-fit: cover`.

### Nombres, dates, devises

- Séparateur milliers : espace fine insécable (`48 500`). Décimales virgule (`69,8 %`), espace avant `%`.
- Montant : `48 500 HTG`. Variation pastille : `↑ 14 %` vert, `↓` rouge.
- Conversion USD : taux démo 1 USD = 131 HTG.
- Dates : « Jeudi 3 déc. », « 12 – 15 déc. », heures « 08:31 ».

---

## 2. Composants partagés

| Composant | Règles clés |
|-----------|-------------|
| **Carte** | Fond blanc, rayon 20-24px, ombre carte, marge 16-20px, titre haut à gauche, action haut à droite. Pleine largeur, demi-largeur, grille. Widget déplaçable. |
| **Carte KPI** | Libellé 12px muted, chiffre 21-24px + unité, pastille variation, tuile icône haut à droite, mini-courbe optionnelle. 4/ligne desktop, 2/ligne mobile (171px). |
| **Carte vedette** (mobile) | Dégradé hero-dark, texte blanc, chiffre 38px, pastille lime, courbe lime, sélecteur période pilule translucide. |
| **Pastille** | Hauteur 22-24px, pilule, 11.5-12px, graisse 600. ok(vert), wa(orange), da(rouge), inf(bleu), ne(gris), nv(marine plein), lime sur fond sombre. |
| **Bouton** | Pilule, hauteur 34-48px, 13.5-14px, graisse 600-700, icône 15px gauche. Principal: emerald + texte navy. Sombre: navy + blanc. Secondaire: blanc + contour border. Petit bouton ligne: 34px. |
| **Bouton rond** | 44-48px, blanc, contour ou ombre légère, icône 18-19px. Recherche, aide, notifications avec badge rouge (18px, chiffre blanc, bordure blanche 2px). |
| **Onglets segmentés** | Fond rgba(0,31,63,.06), hauteur 48px desktop / 38-42px mobile, segment actif navy plein texte blanc. En haut écran desktop. |
| **Filtres pilules** | Rangée pilules 34-36px ; active=navy, inactive=blanc+contour. Défilement horizontal mobile si dépasse. |
| **Ligne de liste** | Avatar/tuile 36-44px, titre 13.5px 700, sous-titre 11.5-12px muted, valeur/bouton à droite, séparateur 1px #F0F3EF. |
| **Tableau** | En-têtes 11,5px majuscules #7A8A9A, lignes 52-56px, statut pastille, montants alignés droite. Desktop uniquement ; mobile = ligne de liste. |
| **Barre progression** | Hauteur 6-7px, fond #EDF1F4, remplissage emerald (lime sur fond sombre). |
| **Interrupteur** | 44×26px, bouton blanc 20px ; actif = emerald. |
| **Graphiques** | Barres arrondies 6px en haut, lignes 2.5px, grille pointillés #E6EBE5, axes 10-11px muted, info-bulle navy. |
| **Tuile module** | Carré rayon 16px, fond #F7F9FB, tuile icône 36-42px, nom 14px 600, aperçu 12px muted, badge compteur haut à droite. |
| **Feuille/panneau** | Mobile : coins hauts 28px, poignée 40×5px, fond assombri rgba(0,20,40,.38). Desktop : panneau flottant 400px, rayon 24px, ombre panneau. |
| **Toast** | Pilule navy, texte blanc 13px, icône validation verte. |

---

## 3. Navigation

| Groupe | Modules |
|--------|---------|
| Essentiel | Tableau de bord, Ventes, Clients, Produits, Achats, Inventaire |
| Pilot AI | Pilot AI (bouton dédié) |
| Finances | Créances, Dettes et paiements, Fournisseurs, Dépenses, Comptabilité |
| Boutique en ligne | Vitrine, Commandes |
| Analyse | Rentabilité, Rapports, Analyses et crédit |
| Organisation | Équipe, Rôles et permissions, Documents, Automatisations, Entreprises |
| Réglages | Notifications, Sauvegarde et sécurité, Paramètres, Abonnement |

**Desktop** : menu latéral flottant carte blanche 236px, à 24px des bords, rayon 24px. Sélecteur commerce, 6 lignes 44px, bouton Pilot AI 52px, 5 lignes catégorie, carte offre en bas.

**Mobile** : pas de fausse barre d'état. En-tête avec lien retour, titre 26-28px. Barre bas pilule blanche 68px, à 14px des bords, 5 emplacements égaux, bouton central vert 58px. Menu feuille du bas.

---

## 4. Animations et interactions

- Courbe unique : `cubic-bezier(.2,.8,.2,1)` (sortie douce). Fermetures : `cubic-bezier(.4,0,1,1)` plus courtes.
- Respecter `prefers-reduced-motion` : remplacer mouvements par fondu 150ms.

**Transitions d'écran** : changer d'onglet (fondue 320ms), ouvrir module (zoom 480ms), descendre niveau (glissement 420ms), retour (360ms), menu mobile (380-420ms), changer catégorie menu mobile (320ms), panneau flottant desktop (300ms).

**Mise en page** : arrivée en cascade (40ms entre cartes, départ 90ms, 420ms chacune), réorganisation FLIP (380ms), indicateur navigation partagé (pilule glissante 420ms).

**Éléments partagés** : titre touché se déplace et grandit jusqu'au h1 (520ms). Carte touchée = point de départ zoom. Ligne liste → fiche.

**Widgets déplaçables** : souris après 6px, tactile appui long 320ms. Pendant glisser : suit le doigt, scale 1.02, ombre `drop-shadow(0 26px 40px rgba(0,31,63,.22))`. Ordre jamais enregistré (revenir à l'origine à la fermeture).

---

## 5. Accessibilité et responsive

- Contraste ≥ 4.5:1. Texte navy sur emerald (jamais blanc sur emerald).
- Vrais éléments : `button` pour actions, `a` pour navigation, `input` + `label` pour champs.
- `aria-label` sur boutons icône uniquement. Icônes décoratives `aria-hidden`.
- Feuilles et panneaux : `role="dialog"`, focus piégé, Échap ferme, focus rendu au déclencheur.
- Couleurs de statut ont toujours texte ou icône.
- Widgets déplaçables ont alternative clavier (flèches haut/bas).
- Pas de défilement horizontal page à 390px.
- Rien ne disparaît mobile : élément sans place s'ouvre en feuille ou écran dédié.

---

## 6. Consignes d'implémentation

- Stack : React + TypeScript + Tailwind CSS (jetons dans `tailwind.config`) + Framer Motion (`AnimatePresence`, `layout`, `layoutId`, `Reorder`).
- Structure : dossier `tokens/`, dossier `components/` (un fichier par composant), dossier `screens/` (un fichier par module, desktop et mobile séparés ou responsive).
- Données : props ou hook ; chiffres démo dans `fixtures/demo-boutique-marie.ts`.
- État widgets : `useState`, jamais dans stockage (revient à l'ordre à l'ouverture).
- Devise : `CurrencyProvider` (HTG/USD + taux) ; `formatMoney(value, currency)`.
- Langue : fichiers `fr.json` et `ht.json`.

---

## Liste de contrôle avant validation d'un écran

- [ ] Tous les éléments de la fiche sont présents, dans l'ordre indiqué
- [ ] Aucune couleur, taille ou ombre écrite en dur hors des jetons
- [ ] Montants formatés avec espace fine et unité en gris
- [ ] Transitions d'entrée et de sortie conformes à la section 4, et `prefers-reduced-motion` respecté
- [ ] Cartes déplaçables à la souris, au toucher (appui long) et au clavier ; ordre perdu à la fermeture
- [ ] Aucun défilement horizontal de la page à 390px
- [ ] Cibles tactiles ≥ 44px, contrastes AA, libellés sur les boutons-icônes