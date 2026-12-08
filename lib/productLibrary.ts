import type { Bilingual } from './plans';

export type LibraryImage = {
  id: string;
  src: string;
  label: Bilingual;
  keywords: string[];
};

export const LIBRARY_BASE = '/bibliotheque/';

const img = (id: string, fr: string, ht: string, keywords: string[]): LibraryImage => ({
  id,
  src: `${LIBRARY_BASE}${id}.webp`,
  label: { fr, ht },
  keywords,
});

export const PRODUCT_LIBRARY: LibraryImage[] = [
  img('diri', 'Riz', 'Diri', ['diri', 'riz', 'rice']),
  img('farin', 'Farine', 'Farin', ['farin', 'farine', 'flour']),
  img('sik', 'Sucre', 'Sik', ['sik', 'sucre', 'sugar']),
  img('lwil', 'Huile', 'Lwil', ['lwil', 'luil', 'huile', 'oil']),
  img('espageti', 'Pâtes', 'Espageti', ['espageti', 'spaghetti', 'spageti', 'makaroni', 'macaroni', 'pates', 'pate alimentaire', 'nouy', 'pasta']),
  img('sos-tomat', 'Sauce tomate', 'Sòs tomat', ['tomat', 'tomate', 'tomato', 'pate de tomate']),
  img('let', 'Lait', 'Lèt', ['let', 'lait', 'milk']),
  img('sadin', 'Sardines', 'Sadin', ['sadin', 'sardine', 'sardines', 'ton', 'thon']),
  img('bouyon', 'Bouillon', 'Bouyon', ['bouyon', 'bouillon', 'maggi', 'kib', 'cube', 'jumbo']),
  img('kafe', 'Café', 'Kafe', ['kafe', 'cafe', 'coffee']),
  img('ze', 'Œufs', 'Ze', ['ze', 'oeuf', 'oeufs', 'egg', 'eggs']),
  img('pen', 'Pain', 'Pen', ['pen', 'pain', 'bread']),
  img('sache-dlo', "Sachet d'eau", 'Sachè dlo', ['sache dlo', 'sachet', 'dlo', 'eau', 'water']),
  img('kola', 'Soda', 'Kola', ['kola', 'cola', 'coca', 'pepsi', 'sprite', 'soda', 'couronne', 'bye', 'biere', 'beer', 'prestige']),
  img('savon', 'Savon', 'Savon', ['savon', 'savonnette', 'soap']),
  img('kat-rechaj', 'Carte de recharge', 'Kat rechaj', ['kat digicel', 'kat natcom', 'kat rechaj', 'digicel', 'natcom', 'rechaj', 'recharge', 'minit']),
  img('bwat', 'Carton', 'Bwat', []),
];

const BY_SRC = new Map(PRODUCT_LIBRARY.map((item) => [item.src, item]));

export function normalizeProductName(value: string | null | undefined): string {
  return String(value ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/œ/g, 'oe')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

export function libraryMatch(name: string | null | undefined): LibraryImage | null {
  const padded = ` ${normalizeProductName(name)} `;
  if (padded.trim() === '') return null;

  let best: { item: LibraryImage; at: number; len: number } | null = null;
  for (const item of PRODUCT_LIBRARY) {
    for (const keyword of item.keywords) {
      const at = padded.indexOf(` ${keyword} `);
      if (at === -1) continue;
      if (!best || at < best.at || (at === best.at && keyword.length > best.len)) {
        best = { item, at, len: keyword.length };
      }
    }
  }
  return best?.item ?? null;
}

export function isLibraryImage(url: string | null | undefined): boolean {
  return !!url && BY_SRC.has(url);
}

export function libraryImageBySrc(url: string | null | undefined): LibraryImage | null {
  return url ? BY_SRC.get(url) ?? null : null;
}

export function productImageSrc(product: { name: string; image_url?: string | null }): string | null {
  return product.image_url || libraryMatch(product.name)?.src || null;
}
