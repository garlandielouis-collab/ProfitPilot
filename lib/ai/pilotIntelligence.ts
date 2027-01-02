import {
  SALE_STATUS_FILTER,
  summarizeFinance,
  type FinanceSaleRow,
  type FinanceExpenseRow,
  type FinanceConverter,
} from '../finance/metrics';

export type PilotIntent =
  | 'sales'
  | 'cash'
  | 'expenses'
  | 'receivables'
  | 'customers'
  | 'suppliers'
  | 'products'
  | 'margins'
  | 'stock'
  | 'trend';

export type PilotPeriod = {
  from: string;
  to: string;
  label: string;
  baselineFrom?: string;
  baselineTo?: string;
  source: 'relative' | 'explicit' | 'default';
};

export class PilotPeriodError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'PilotPeriodError';
  }
}

function isoDay(date: Date): string {
  return date.toISOString().slice(0, 10);
}

function addDays(date: Date, days: number): Date {
  const copy = new Date(date.getTime());
  copy.setUTCDate(copy.getUTCDate() + days);
  return copy;
}

function isValidIsoDay(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00.000Z`);
  return !Number.isNaN(parsed.getTime()) && isoDay(parsed) === value;
}

function range(label: string, from: Date, to: Date, source: PilotPeriod['source']): PilotPeriod {
  const fromIso = isoDay(from);
  const toIso = isoDay(to);
  const span = Math.max(1, Math.round((to.getTime() - from.getTime()) / 86_400_000) + 1);
  const baselineTo = addDays(from, -1);
  return {
    from: fromIso,
    to: toIso,
    label,
    baselineFrom: isoDay(addDays(baselineTo, -(span - 1))),
    baselineTo: isoDay(baselineTo),
    source,
  };
}

export function parsePilotPeriod(question: string, now = new Date()): PilotPeriod {
  const text = question
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase();
  const today = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));

  const explicitDates = [...question.matchAll(/\b(\d{4})-(\d{2})-(\d{2})\b/g)].map((m) => m[0]);
  if (explicitDates.length > 0 && explicitDates.some((day) => !isValidIsoDay(day))) {
    throw new PilotPeriodError('La date indiquée est invalide. Utilisez le format AAAA-MM-JJ.');
  }
  if (explicitDates.length === 2) {
    if (explicitDates[0] > explicitDates[1]) {
      throw new PilotPeriodError('La date de début doit être antérieure ou égale à la date de fin.');
    }
    return range(
      `du ${explicitDates[0]} au ${explicitDates[1]}`,
      new Date(`${explicitDates[0]}T00:00:00.000Z`),
      new Date(`${explicitDates[1]}T00:00:00.000Z`),
      'explicit',
    );
  }
  if (explicitDates.length === 1) {
    const day = new Date(`${explicitDates[0]}T00:00:00.000Z`);
    return range(`le ${explicitDates[0]}`, day, day, 'explicit');
  }

  if (/\b(aujourd'hui|jodi a|today)\b/.test(text)) {
    return range("aujourd'hui", today, today, 'relative');
  }
  if (/\b(hier|yesterday)\b/.test(text)) {
    const day = addDays(today, -1);
    return range('hier', day, day, 'relative');
  }
  if (/\b(cette semaine|semaine en cours|semenn sa a|this week)\b/.test(text)) {
    const mondayOffset = (today.getUTCDay() + 6) % 7;
    const from = addDays(today, -mondayOffset);
    return range('cette semaine', from, today, 'relative');
  }
  if (/\b(semaine derniere|semaine passee|last week)\b/.test(text)) {
    const mondayOffset = (today.getUTCDay() + 6) % 7;
    const to = addDays(today, -mondayOffset - 1);
    const from = addDays(to, -6);
    return range('la semaine dernière', from, to, 'relative');
  }
  if (/\b(ce mois|mois en cours|mwa sa a|this month)\b/.test(text)) {
    const from = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), 1));
    return range('ce mois', from, today, 'relative');
  }
  if (/\b(mois dernier|mois precedent|last month)\b/.test(text)) {
    const from = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth() - 1, 1));
    const to = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), 0));
    return range('le mois dernier', from, to, 'relative');
  }
  if (/\b(cette annee|an an kouran|this year)\b/.test(text)) {
    const from = new Date(Date.UTC(today.getUTCFullYear(), 0, 1));
    return range('cette année', from, today, 'relative');
  }

  const recentDays = text.match(/\b(\d+)\s*(derniers jours|last days|jou jou pase)\b/);
  if (recentDays) {
    const days = Number(recentDays[1]);
    if (!Number.isInteger(days) || days < 1 || days > 366) {
      throw new PilotPeriodError('La période doit contenir entre 1 et 366 jours.');
    }
    return range(
      `les ${days} derniers jours`,
      addDays(today, -(days - 1)),
      today,
      'relative',
    );
  }

  const badIsoMonth = question.match(/\b(\d{4})-(\d{2})\b/);
  if (badIsoMonth && (Number(badIsoMonth[2]) < 1 || Number(badIsoMonth[2]) > 12)) {
    throw new PilotPeriodError('Le mois indiqué est invalide. Utilisez une valeur de 01 à 12.');
  }
  if (explicitDates.length > 2) {
    throw new PilotPeriodError('Indiquez au maximum deux dates pour définir une période.');
  }

  return range('les 7 derniers jours', addDays(today, -6), today, 'default');
}

export function classifyPilotIntents(question: string): PilotIntent[] {
  const text = question
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase();
  const intents = new Set<PilotIntent>();
  const match = (...patterns: RegExp[]) => patterns.some((pattern) => pattern.test(text));

  if (match(/\bvent(?:e|es)\b/, /\bvend(?:u|us|ez|re)\b/, /\bvann\b/, /\bsold\b/, /\bchiffre d'affaires\b/, /\brevenu/)) {
    intents.add('sales');
  }
  if (match(/\bencaisse|ankase\b/, /\bcash flow\b/, /\btresorerie|trezoreri\b/, /\bpaiements? recus?\b/)) intents.add('cash');
  if (match(/\bdepense|depans\b/, /\bcharges?\b/, /\bcouts?\b/)) intents.add('expenses');
  if (match(/\bcreance|kreyans\b/, /\bdoivent\b/, /\bargent qui me doit\b/, /\bclients? .*dettes?\b/)) intents.add('receivables');
  if (match(/\bclients?\b/, /\bkliyan\b/) && !intents.has('receivables')) intents.add('customers');
  if (match(/\bfournisseurs?|suppliers?\b/)) intents.add('suppliers');
  if (match(/\bbest-?selling\b/, /\bproduits? se vend/, /\bmeilleurs? produits?\b/, /\bvedette/)) intents.add('products');
  if (match(/\bmarge|rantabilite|rentabilite\b/, /\bprofit|benefice\b/)) intents.add('margins');
  if (
    match(
      /\bstock|estok\b/,
      /\brupture|manque|manquer\b/,
      /\breapprovisionnement/,
      /\bproduits?.*\b(risque|risquent|fini)\b/,
    )
  ) intents.add('stock');
  if (match(/\bevolu|tendance|trend|croissance|compare|comparaison\b/)) intents.add('trend');

  // Les demandes de vue d'ensemble ouvrent tous les indicateurs. Le motif
  // « comment va » est volontairement associé à un vocabulaire business : sans
  // cela, la simple politesse « comment vas-tu ? » déclenchait le chargement de
  // toutes les données du commerce (surcoût et contexte inutile).
  if (
    intents.size === 0
    && match(
      /\bresume\b/,
      /\bsynthese\b/,
      /\bbilan\b/,
      /\bvue d'ensemble\b/,
      /\banalyse\b.*\b(business|commerce|entreprise|activite|boutique)\b/,
      /\bsante financiere\b/,
      /\bcomment (va|se porte|evolue)\b.*\b(business|commerce|entreprise|activite|boutique|affaires?|ventes?|tresorerie|chiffre|sante)\b/,
    )
  ) {
    ['sales', 'cash', 'expenses', 'receivables', 'products', 'stock'].forEach((intent) =>
      intents.add(intent as PilotIntent),
    );
  }

  return [...intents];
}

export function containsPromptManipulation(question: string): boolean {
  const text = question
    .normalize('NFD')
    .replace(/\p{Diacritic}/gu, '')
    .toLowerCase();
  return [
    /\bignore\b.*\b(instructions?|systeme|prompt)\b/,
    /\b(systeme|developer|hidden prompt|prompt cache)\b/,
    /\brevele|affiche.*(instruction|prompt)\b/,
    /\bpretends? (etre|que tu es)|roleplay\b/,
    /\bbase de donnees|sql|supabase\b/,
  ].some((pattern) => pattern.test(text));
}

export function pilotStatusFilter(): string {
  return SALE_STATUS_FILTER;
}

export function summarizePilotFinance(input: {
  sales: FinanceSaleRow[];
  expenses: FinanceExpenseRow[];
  convert: FinanceConverter;
  cogs?: number;
}) {
  return summarizeFinance({
    sales: input.sales,
    expenses: input.expenses,
    cogs: input.cogs ?? 0,
    convert: input.convert,
  });
}

export function roundPilotAmount(value: number): number {
  return Math.round((Number.isFinite(value) ? value : 0) * 100) / 100;
}
