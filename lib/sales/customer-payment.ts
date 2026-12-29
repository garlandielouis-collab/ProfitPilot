'use client';

// ─────────────────────────────────────────────────────────────────────────────
// Customer Payment Recovery — Récupération des paiements clients
//
// Un encaissement client saisi dans ProfitPilot doit survivre à un
// rechargement de l'application, même hors-ligne. Chaque paiement porte un
// clientRef (clé d'idempotence) et un expectedBusinessId pour éviter tout
// doublon ou rejet sur la mauvaise entreprise.
//
// Les paiements en attente sont conservés dans IndexedDB (voir
// lib/sales/pending-payment.ts) et rejoués dès que la connexion revient.
// ─────────────────────────────────────────────────────────────────────────────

import {
  queuePayment,
  listPendingPayments,
  removePendingPayment,
  markAttempt,
  newClientRef,
  type PendingPayment,
} from './pending-payment';
import { recordReceivablePayment } from '../../app/actions/receivables';
import { markCustomerCreditPaid } from '../../app/actions/customers';
import { unwrap } from '../../lib/actionResult';
import { toast } from 'sonner';

export type CustomerPaymentInput = {
  /** Vente à crédit concernée (optionnel — paiement direct sur compte client si absent). */
  saleId?: string;
  /** Client qui paie. */
  customerId: string;
  /** Montant encaissé. */
  amount: number;
  /** Devise du montant. */
  currency: 'HTG' | 'USD';
  /** Mode de paiement. */
  paymentMethod: 'Cash' | 'MonCash' | 'Natcash' | 'Card' | 'Virement' | 'Chèque';
  /** Entreprise qui saisit le paiement — vérifiée avant rejet. */
  expectedBusinessId: string;
  /** Libellé facultatif pour l'écriture comptable. */
  label?: string;
};

export type PaymentRefusalReason =
  | 'forbidden'
  | 'invalid_amount'
  | 'offline_queued'
  | 'business_mismatch'
  | 'not_found'
  | 'already_settled'
  | 'cancelled'
  | 'changed'
  | 'exceeds_balance'
  | 'network_error';

export type CustomerPaymentResult =
  | { settled: true; amount: number; currency: 'HTG' | 'USD'; clientRef: string }
  | { settled: false; reason: PaymentRefusalReason };

/**
 * Enregistre un paiement client.
 *
 * Si `clientRef` est fourni (rejet d'un paiement en attente), il est réutilisé
 * tel quel pour l'idempotence. Sinon, un nouveau `clientRef` est généré.
 *
 * Si le réseau est disponible, appelle l'action serveur directement. Le
 * `clientRef` est transmis pour l'idempotence côté serveur : un même rejet
 * ne crée jamais deux paiements.
 *
 * Si le réseau est coupé, met en file dans IndexedDB pour rejeu ultérieur.
 * Le paiement sortira de la file dès que le rejeu aura réussi.
 */
export async function recordCustomerPayment(
  input: CustomerPaymentInput,
  clientRef?: string,
): Promise<CustomerPaymentResult> {
  const {
    amount,
    currency,
    paymentMethod,
    customerId,
    saleId,
    expectedBusinessId,
    label,
  } = input;

  if (typeof amount !== 'number' || !Number.isFinite(amount) || amount <= 0) {
    return { settled: false, reason: 'invalid_amount' };
  }

  const ref = clientRef ?? newClientRef();

  const payload = {
    business_id: expectedBusinessId,
    customer_id: customerId,
    sale_id: saleId ?? null,
    amount,
    currency,
    payment_method: paymentMethod,
    client_ref: ref,
    label: label ?? `Règlement client — ${customerId.slice(0, 8)}`,
  };

  // Hors-ligne : mettre en file immédiatement plutôt que de faire échouer le paiement.
  if (typeof navigator !== 'undefined' && navigator.onLine === false) {
    await queuePayment(ref, payload, expectedBusinessId);
    window.dispatchEvent(new Event('pp:payment-queued'));
    toast.success('Paiement conservé sur ce téléphone. Il partira dès le retour du réseau.');
    return { settled: false, reason: 'offline_queued' };
  }

  try {
    // Vente à crédit : utiliser le cœur d'encaissement existant (receivables.ts).
    // Il comporte déjà un verrou conditionnel (UPDATE avec condition sur
    // paid_amount / payment_status) qui empêche les écritures concurrentes.
    if (saleId) {
      const result = await recordReceivablePayment(saleId, amount, paymentMethod, ref);
      if (result.settled) {
        return { settled: true, amount: result.amount, currency: result.currency, clientRef: ref };
      }
      return { settled: false, reason: mapRefusalReason(result.reason) };
    }

    // Paiement direct sur le compte client (sans vente spécifique) :
    // délègue à markCustomerCreditPaid qui encaisse le reste dû.
    const actionResult = await markCustomerCreditPaid(customerId, ref);
    const result = unwrap(actionResult);
    if (result.settled) {
      return { settled: true, amount: result.amount, currency: result.currency, clientRef: ref };
    }
    return { settled: false, reason: mapCreditReason(result.reason) };
  } catch (err) {
    // Coupure réseau pendant l'appel : mettre en file pour rejeu ultérieur.
    // Le clientRef garantit qu'un rejeu ne créera pas de doublon même si la
    // requête était en fait passée côté serveur.
    await queuePayment(ref, payload, expectedBusinessId);
    window.dispatchEvent(new Event('pp:payment-queued'));
    toast.success('Réseau coupé. Le paiement est gardé et partira tout seul.');
    return { settled: false, reason: 'offline_queued' };
  }
}

/** Mappe les raisons de refus de receivables.ts vers PaymentRefusalReason. */
function mapRefusalReason(reason: string): PaymentRefusalReason {
  switch (reason) {
    case 'forbidden': return 'forbidden';
    case 'invalid_amount': return 'invalid_amount';
    case 'exceeds_balance': return 'exceeds_balance';
    case 'not_found': return 'not_found';
    case 'already_settled': return 'already_settled';
    case 'cancelled': return 'cancelled';
    case 'changed': return 'changed';
    default: return 'network_error';
  }
}

/** Mappe les raisons de refus de customers.ts vers PaymentRefusalReason. */
function mapCreditReason(reason: string): PaymentRefusalReason {
  switch (reason) {
    case 'already_settled': return 'already_settled';
    case 'cancelled': return 'cancelled';
    case 'changed': return 'changed';
    default: return 'network_error';
  }
}

/**
 * Rejoue un paiement client en attente depuis IndexedDB.
 *
 * Utilisé par le composant de synchronisation dès que la connexion revient.
 * Le `clientRef` original est réutilisé pour garantir l'idempotence.
 */
export async function replayPendingPayment(
  entry: PendingPayment,
): Promise<CustomerPaymentResult> {
  const payload = entry.payload as Record<string, unknown>;

  return recordCustomerPayment(
    {
      saleId: payload.sale_id as string | undefined,
      customerId: payload.customer_id as string,
      amount: Number(payload.amount),
      currency: (payload.currency as 'HTG' | 'USD') ?? 'HTG',
      paymentMethod: (payload.payment_method as CustomerPaymentInput['paymentMethod']) ?? 'Cash',
      expectedBusinessId: entry.expectedBusinessId,
      label: payload.label as string | undefined,
    },
    entry.clientRef,
  );
}

/**
 * Liste les paiements clients en attente dans IndexedDB, filtrés par
 * expectedBusinessId pour ne rejouer que ceux de l'entreprise courante.
 */
export async function getPendingPaymentsForBusiness(
  expectedBusinessId: string,
): Promise<PendingPayment[]> {
  const all = await listPendingPayments();
  return all.filter((p) => p.expectedBusinessId === expectedBusinessId);
}

/**
 * Compte les paiements en attente pour une entreprise donnée.
 */
export async function countPendingPaymentsForBusiness(
  expectedBusinessId: string,
): Promise<number> {
  const all = await listPendingPayments();
  return all.filter((p) => p.expectedBusinessId === expectedBusinessId).length;
}

/**
 * Supprime un paiement de la file après rejet réussi.
 */
export async function clearPendingPayment(clientRef: string): Promise<void> {
  await removePendingPayment(clientRef);
}

/**
 * Marque un échec de rejet (une tentative consommée).
 */
export async function recordPaymentAttempt(entry: PendingPayment, error: string): Promise<void> {
  await markAttempt(entry, error);
}
