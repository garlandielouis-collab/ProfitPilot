import type { Config } from 'tailwindcss';
import { themeColors } from './theme.config';

// ─────────────────────────────────────────────────────────────────────────────
// ProfitPilot — Tokens d'interface
//
// Ce fichier est le point de passage obligé de l'audit (§4.3, §4.4, §3.2, §3.4).
// Les échelles par défaut de Tailwind y sont REDÉFINIES, pas seulement étendues :
// c'est ce qui fait migrer mécaniquement les ~1 800 classes déjà écrites dans
// l'application vers le système, sans réécrire chaque fichier.
//
//   Typographie  4 tailles + 1 variante montants   §4.5
//   Graisses      5 (400/500/600/700/800)          §4.5
//   Ombres        5 (card, card-mobile, panel, featured-dark, pop)  §4.6
//   Rayons        7 (inner, sm, md, control, surface, card, panel, pill)
//   Espacement    grille de 8 + écarts cartes et marges écran   §4.6
//   Transitions   cubic-bezier(.2,.8,.2,1) — sortie douce          §4.4
// ─────────────────────────────────────────────────────────────────────────────

// ── Typographie : 4 tailles — l'échelle du §12, à la lettre ──────────────────
// « Échelle cible de ProfitPilot, quatre tailles : 12 (métadonnées : dates,
//   mentions), 14 (corps : lignes de liste, descriptions), 16 (contenu
//   important : montants de liste, libellés de boutons), 24 (titres d'écran).
//   Plus 32 pour l'unique montant héro du tableau de bord. »
//
// L'échelle précédente — 13 / 15 / 17 / 22 — était un compromis : plancher
// relevé d'un point pour le plein soleil, titre abaissé de deux. Elle respectait
// le NOMBRE de tailles mais aucune de ses VALEURS. Or le §12 ne donne pas une
// fourchette, il donne quatre nombres ; et une échelle inventée, même
// raisonnable, redevient un jugement personnel — exactement ce que « UI is not
// art » (§5) demande de retirer du travail.
//
// Ce que le passage change vraiment : le corps descend de 15 à 14 et les
// mentions de 13 à 12, mais le titre d'écran monte de 24 à 24 (32px selon bible §4.5).
//
// Les 12 px sont désormais le plancher du produit. Le §12 les autorise
// explicitement pour les métadonnées ; les deux seuls refuges SOUS 12 qu'il
// concède — labels d'onglets et pastille de notification — restent inutilisés.
//
// Interlignes : la règle du §13 (1,3 à 1,4 × la taille), arrondie au multiple
// de 4 pour que le rythme vertical retombe sur la grille du §1. Le corps de 14
// prend 20, la valeur que le cours donne lui-même en exemple.
type FontSizeDef = [string, { lineHeight: string; fontWeight?: string; letterSpacing?: string }];

const NOTE: FontSizeDef   = ['0.75rem', { lineHeight: '1rem'   }];  // 12/16 — mentions, dates
const BODY: FontSizeDef   = ['0.875rem', { lineHeight: '1.25rem', fontWeight: '500' }];  // 14/20 — corps, graisse 500 (bible §4.5)
const CARD: FontSizeDef   = ['0.96875rem', { lineHeight: '1.5rem', fontWeight: '600', letterSpacing: '-0.02em' }];  // 15.5px/24 — titre de carte (bible §4.5)
const SCREEN: FontSizeDef = ['2rem',  { lineHeight: '2.5rem', fontWeight: '600', letterSpacing: '-0.08em' }];  // 32/40 — titre d'écran (bible §4.5)
const AMOUNT_KPI: FontSizeDef = ['1.5rem', { lineHeight: '1.75rem', fontWeight: '700' }];  // 24px — chiffre de carte KPI (bible §4.5)
const AMOUNT_HERO: FontSizeDef = ['2.375rem', { lineHeight: '2.625rem', fontWeight: '700', letterSpacing: '-0.12em' }];  // 38px — grand chiffre vedette (bible §4.5)

// ── Ombres : 5 seulement, et la recette du §24 ───────────────────────────────
// « L'ombre par défaut est toujours laide. » La recette de la masterclass, à la
// lettre : couleur = l'accent assombri, jamais du noir pur ; X = 0 ; blur = 2×Y
// (Y 4 → blur 8) ; spread légèrement négatif ; opacité ajustée ensuite.
//
// Ces deux ombres étaient teintées anthracite (15,23,42) — le gris neutre que
// le §15 chasse par ailleurs du texte — et leur flou ne suivait aucune règle
// (1/2, puis 4/12, puis 16/40). Elles sont désormais marine (0,31,63), la
// couleur de la marque assombrie, et leur géométrie se lit d'un coup d'œil.
//
// Le spread négatif est ce qui empêche l'ombre de « baver » sous la carte : elle
// se resserre à l'aplomb de l'objet au lieu de le border.
//
// Une carte qui a besoin d'une ombre dure pour se détacher manque de contraste ;
// l'ombre ne ferait que le masquer (§3.2). D'où le choix, partout où l'écran est
// dense : la bordure fine OU l'ombre, jamais les deux.
const SHADOW_CARD = '0 12px 32px rgba(0,31,63,0.07)';
const SHADOW_POP  = '0 16px 40px rgba(0,31,63,0.14)';

const config: Config = {
  darkMode: 'class',
  content: ['./app/**/*.{js,ts,jsx,tsx}', './components/**/*.{js,ts,jsx,tsx}'],
  theme: {
    // ── Espacement — grille de 8 points ──────────────────────
    // Les quatre crans hors grille de Tailwind sont ramenés sur la grille.
    // Un seul édit ici corrige les ~1 070 valeurs fautives comptées dans le
    // code (py-2.5, gap-1.5, mt-0.5, py-3.5…) sans toucher aux écrans.
    extend: {
      spacing: {
        '0.5': '0.25rem',   // 2  → 4
        '1.5': '0.5rem',    // 6  → 8
        '2.5': '0.75rem',   // 10 → 12
        '3.5': '1rem',      // 14 → 16
        '4.5': '1.25rem',   // 18 → 20
        '13':  '3.25rem',   // 52 — hauteur de cible confortable
        // ── Trois hauteurs de bouton, pas plus (masterclass §8) ──────────
        // « Un bouton fait au minimum 40 de haut ; 44 est optimal, 48 mieux
        //   encore, et le cours choisit 56 pour ses actions principales.
        //   Au-delà de 60, le bouton devient grotesque. » La plage utile est
        //   étroite et connue : trois valeurs se retiennent, six se subissent.
        'touch':  '2.75rem', // 44 — cible tactile minimale (§5.9) · contrôle contextuel
        'action': '3rem',    // 48 — action secondaire
        'hero':   '3.5rem',  // 56 — l'action principale de l'écran, une par écran
        'nav':   '4.5rem',  // 72 — hauteur de la barre de navigation mobile
        // ── Espacements spécifiques à la bible du design (section 1) ───────
        'gap-card': '1.75rem',  // 28px — écart entre cartes desktop
        'gap-card-mobile': '1.25rem',  // 20px — écart entre cartes mobile
        'margin-desktop': '1.5rem',  // 24px — marge d'écran desktop
        'margin-mobile': '1rem',  // 16px — marge latérale mobile
      },

      colors: themeColors,

      // ── Une seule police (masterclass §10) ───────────────────
      // `display` pointait sur une seconde famille (Plus Jakarta Sans) que
      // personne n'utilisait. Les trois alias mènent à Inter : les titres se
      // distinguent par la TAILLE et la GRAISSE, pas par une autre police.
      fontFamily: {
        sans:    ['var(--font-inter)', 'Inter', 'system-ui', 'sans-serif'],
        display: ['var(--font-inter)', 'Inter', 'system-ui', 'sans-serif'],
        // Chasse fixe pour les montants : « 1 111 HTG » et « 8 888 HTG »
        // occupent la même largeur, la carte ne saute plus (§4.3).
        amount:  ['var(--font-inter)', 'Inter', 'system-ui', 'sans-serif'],
      },

      transitionTimingFunction: {
        // Une seule courbe pour toute l'application : entrées et sorties se
        // reconnaissent d'un écran à l'autre. (bible §4.4 — sortie douce)
        pp: 'cubic-bezier(0.2, 0.8, 0.2, 1)',
        // Fermetures utilisent cubic-bezier(.4,0,1,1) et sont plus courtes.
        close: 'cubic-bezier(0.4, 0, 1, 1)',
      },
      transitionDuration: {
        press: '90ms',    // retour au doigt — sous les 100 ms exigés (§3.7)
        move:  '320ms',   // transitions d'écran (onglets, bible §4.4)
        zoom:  '480ms',   // zoom container transform (bible §4.4)
        slide: '420ms',   // glissement latéral (bible §4.4)
        back:  '360ms',   // retour (bible §4.4)
        menu:  '380ms',   // menu mobile (bible §4.4)
        panel: '300ms',   // panneau flottant desktop (bible §4.4)
        moment:'680ms',   // les six moments chorégraphiés (§7)
      },
    },

    // ── Redéfinitions (hors `extend`) : elles remplacent l'échelle Tailwind ──

    fontSize: {
      // Les quatre rôles, nommés par leur usage (bible §4.5).
      note:   NOTE,   // 12px — métadonnées, dates, unités
      body:   BODY,   // 14px, 500 — corps, lignes de liste, descriptions
      card:   CARD,   // 15.5px, 600, −0.2px — contenu important, titres de carte
      screen: SCREEN, // 32px, 600, −0.8px — titre d'écran

      // Variante montants — toujours associée à `.amount` (chasse fixe).
      // Elle REPREND la taille du titre d'écran : le §12 veut quatre tailles,
      // pas quatre tailles plus deux pour les chiffres. Seul l'interligne
      // change, resserré parce qu'un montant tient sur une ligne.
      amount:      AMOUNT_KPI,   // 24px — chiffre de carte KPI
      'amount-lg': AMOUNT_HERO,  // 38px, 700 — montant héro, une fois par écran

      // Alias hérités : les classes déjà écrites retombent sur les 4 rôles.
      xs:     NOTE,     // 12px — toutes les mentions
      sm:     BODY,     // 14px — le corps de l'application
      base:   BODY,
      lg:     CARD,
      xl:     SCREEN,
      '2xl':  SCREEN,

      // Tailles d'affichage — réservées aux pages publiques (landing, prix).
      // Interdites dans le produit : un écran a UN titre, en 32px.
      '3xl': ['1.75rem', { lineHeight: '2rem'    }],
      '4xl': ['2.25rem', { lineHeight: '2.5rem'  }],
      '5xl': ['3rem',    { lineHeight: '3.25rem' }],
      '6xl': ['3.75rem', { lineHeight: '4rem'    }],
    },

    // ── Graisses : 5, et une exception nommée (masterclass §11) ──────────
    // « Regular (400) pour tout le contenu, semibold (600) pour les titres, les
    //   montants importants et les libellés de boutons. Bold (700) toléré
    //   uniquement pour le montant héro du tableau de bord. »
    //
    // Les six noms de Tailwind retombaient tous sur 400 ou 700. Deux valeurs
    // dans la configuration, oui — mais UNE SEULE graisse lourde à l'écran, et
    // 1 151 classes la portaient. « Si tout est en gras, rien n'est en gras » :
    // le piège du §11, écrit dans le fichier de tokens.
    //
    // Le 700 quitte donc les alias hérités et devient un token nommé,
    // font-hero, qu'on ne peut plus écrire par distraction.
    fontWeight: {
      normal:    '400', // tout le contenu
      medium:    '500', // texte courant (bible §4.5)
      semibold:  '600', // titres, montants, libellés de boutons
      bold:      '600',
      extrabold: '800', // montants vedettes, éléments forts
      black:     '800',
      hero:      '700', // le montant héro, une fois par écran — pas davantage
    },

    // ── Rayons : 7, en ÉCHELLE DESCENDANTE (masterclass §23) ───────────
    // « Un élément arrondi DANS un élément arrondi prend un rayon plus petit,
    //   pour que le liseré entre les deux reste uniforme. »
    // La carte (20-24px) contient le contrôle (12px) qui contient l'image (4-8px).
    // Jamais égal, jamais l'inverse : deux rayons identiques emboîtés font un
    // liseré qui s'épaissit dans les angles, et c'est ce qui « fait cheap ».
    borderRadius: {
      none:    '0',
      inner:   '0.5rem',      // 8px — contenu posé dans un contrôle (vignette, photo)
      sm:      '0.625rem',    // 10px — tuiles d'icône (petites)
      md:      '1rem',        // 16px — tuiles de module
      control: '0.75rem',     // 12px — champs de saisie, contrôles
      surface: '1.25rem',     // 20px — cartes (rayon de base, bible §4.6)
      card:    '1.5rem',      // 24px — cartes plus grandes (bible §4.6)
      panel:   '1.75rem',     // 28px — panneaux et feuilles (bible §4.6)
      pill:    '9999px',      // boutons et pastilles (pilule, bible §4.6)
      full:    '9999px',
    },

    // ── Ombres : 5, alias hérités compris ────────────────────
    boxShadow: {
      none:    'none',
      card:    SHADOW_CARD,            // 0 12px 32px rgba(0,31,63,0.07) — carte desktop
      sm:      SHADOW_CARD,
      DEFAULT: SHADOW_CARD,
      md:      SHADOW_CARD,
      'card-mobile': '0 1px 2px rgba(20,45,30,0.05), 0 10px 26px rgba(20,45,30,0.06)', // carte mobile (bible §4.6)
      pop:     SHADOW_POP,
      lg:      SHADOW_POP,
      xl:      SHADOW_POP,
      '2xl':   SHADOW_POP,
      panel:   '0 30px 70px rgba(0,31,63,0.24)', // panneau flottant (bible §4.6)
      'featured-dark': '0 14px 30px rgba(11,35,64,0.22)', // carte vedette sombre (bible §4.6)
      inner:   'inset 0 1px 2px rgba(15,23,42,0.06)',
      nav:     '0 -1px 0 0 rgba(226,232,240,1)',
    },
    backgroundImage: {
      'hero-dark': 'radial-gradient(1000px 700px at 4% 0%, #0B2340, transparent 62%), radial-gradient(900px 760px at 100% 100%, #113937, transparent 60%), linear-gradient(135deg, #0B2340 0%, #113937 50%, #1E6B45 100%)',
      'hero-light': 'radial-gradient(1000px 700px at 4% 0%, #E3F6EA, transparent 62%), radial-gradient(900px 760px at 100% 100%, #D1F0E4, transparent 60%), linear-gradient(135deg, #E3F6EA 0%, #D1F0E4 50%, #B4E4C7 100%)',
    },
  },
  plugins: [],
};

export default config;