'use client';

import { useEffect, useRef } from 'react';

/**
 * Ouvre le formulaire de CRÉATION quand l'URL porte `?new=1` — les cartes
 * d'action du dashboard (`/products?new=1`, `/expenses?new=1`,
 * `/customers?new=1`) promettent d'ajouter immédiatement. Sans ce hook,
 * l'utilisateur atterrissait sur une liste avec le formulaire fermé (lien mort).
 *
 * Le paramètre est retiré de l'URL après ouverture : un rafraîchissement ne
 * rouvre pas la modale et l'URL reste partageable/propre. La logique lit
 * `window.location` au montage (pas de `useSearchParams`) pour éviter toute
 * frontière `<Suspense>` supplémentaire dans les écrans qui ne l'ont pas.
 */
export function useCreateFromNewParam(open: () => void): void {
  const openRef = useRef(open);
  openRef.current = open;

  useEffect(() => {
    if (typeof window === 'undefined') return;
    const params = new URLSearchParams(window.location.search);
    if (params.get('new') !== '1') return;

    openRef.current();

    params.delete('new');
    const query = params.toString();
    const nextUrl = query
      ? `${window.location.pathname}?${query}`
      : window.location.pathname;
    window.history.replaceState(window.history.state, '', nextUrl);
  }, []);
}
