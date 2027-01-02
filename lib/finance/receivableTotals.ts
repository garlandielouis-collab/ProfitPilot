// ═════════════════════════════════════════════════════════════════════════════
// Créances — agrégation des soldes dans la devise de RAPPORT de l'entreprise.
//
// La vue `v_receivables` porte une devise par ligne (une vente à crédit peut
// être en USD quand le commerce tient ses comptes en HTG). Additionner les
// `balance_due` bruts mélangeait 100 USD et 5 000 HTG en « 5 100 HTG ». Ce
// module applique la règle unique de conversion (makeToReport) :
//   • même devise        → montant tel quel ;
//   • devise convertible → montant converti ;
//   • taux absent        → ligne EXCLUE du total et COMPTÉE, pour que l'UI
//                          annonce un total incomplet plutôt qu'un faux chiffre.
//
// Module pur : aucune lecture base, aucune devise inventée.
// ═════════════════════════════════════════════════════════════════════════════

import type { FinanceConverter } from './metrics';

export type ReceivableTotalRow = {
  balanceDue: number | string | null | undefined;
  currency?: string | null;
  status?: string | null;
};

export type ReceivableTotals = {
  /** Solde total de toutes les créances ouvertes, en devise de rapport. */
  totalOutstanding: number;
  /** Part de ce total dont l'échéance est dépassée (overdue/critical). */
  totalOverdue: number;
  /** Lignes en devise étrangère laissées de côté faute de taux valide. */
  unconvertedCount: number;
};

function round2(value: number): number {
  return Math.round((Number.isFinite(value) ? value : 0) * 100) / 100;
}

/**
 * Additionne les soldes de créances convertis. `isOverdue` distingue la part
 * en retard (par défaut : statuts `overdue` / `critical`).
 */
export function summarizeReceivableTotals(
  rows: ReadonlyArray<ReceivableTotalRow>,
  convert: FinanceConverter,
  isOverdue: (row: ReceivableTotalRow) => boolean = (row) =>
    row.status === 'overdue' || row.status === 'critical',
): ReceivableTotals {
  let totalOutstanding = 0;
  let totalOverdue = 0;
  let unconvertedCount = 0;

  rows.forEach((row, index) => {
    const raw = Number(row.balanceDue ?? 0);
    if (!Number.isFinite(raw) || raw === 0) return;
    const value = convert(raw, row.currency ?? null, `receivable-total:${index}`);
    if (value === null) {
      unconvertedCount += 1;
      return;
    }
    totalOutstanding += value;
    if (isOverdue(row)) totalOverdue += value;
  });

  return {
    totalOutstanding: round2(totalOutstanding),
    totalOverdue: round2(totalOverdue),
    unconvertedCount,
  };
}
