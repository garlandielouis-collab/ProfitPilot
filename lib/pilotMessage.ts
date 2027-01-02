// ═════════════════════════════════════════════════════════════════════════════
// PilotAI — métadonnées d'analyse attachées aux réponses de l'assistant.
//
// La route /api/ai/chat enregistre sur chaque message assistant une enveloppe
// `metadata` (période résolue, devise de rapport, indicateurs calculés). Ce
// module définit la forme LUE par l'interface et un normalisateur tolérant :
// une ancienne réponse sans métadonnées, ou une forme inattendue, ne doit
// jamais casser le rendu d'une bulle.
//
// Module pur, sans React ni accès base : importable par les actions serveur,
// les hooks client et les composants.
// ═════════════════════════════════════════════════════════════════════════════

export type PilotMessageMeta = {
  /** Libellé humain de la période (« cette semaine », « du … au … »). */
  periodLabel?: string;
  periodFrom?: string;
  periodTo?: string;
  /** Devise de tous les montants du contexte ('HTG' | 'USD'). */
  currency?: string;
  /** Indicateurs réellement calculés pour cette réponse. */
  indicators: string[];
};

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

/**
 * Transforme le JSON `metadata` de la table `ai_messages` en forme d'affichage.
 * Retourne `undefined` quand il n'y a rien d'exploitable (ancien message).
 */
export function normalizePilotMeta(raw: unknown): PilotMessageMeta | undefined {
  const root = asRecord(raw);
  if (!root) return undefined;

  const period = asRecord(root.period);
  const indicators = Array.isArray(root.indicators)
    ? root.indicators.filter((item): item is string => typeof item === 'string' && item.trim().length > 0)
    : [];
  const currency = typeof root.currency === 'string' && root.currency.trim()
    ? root.currency.trim()
    : undefined;
  const periodLabel = period && typeof period.label === 'string' && period.label.trim()
    ? period.label.trim()
    : undefined;
  const periodFrom = period && typeof period.from === 'string' ? period.from : undefined;
  const periodTo = period && typeof period.to === 'string' ? period.to : undefined;

  if (!periodLabel && !periodFrom && !currency && indicators.length === 0) return undefined;

  return { periodLabel, periodFrom, periodTo, currency, indicators };
}

/** Texte de période sûr à afficher : le libellé, sinon l'intervalle ISO. */
export function pilotPeriodText(meta: PilotMessageMeta | undefined): string {
  if (!meta) return '';
  if (meta.periodLabel) return meta.periodLabel;
  if (meta.periodFrom && meta.periodTo) return `${meta.periodFrom} → ${meta.periodTo}`;
  return '';
}
