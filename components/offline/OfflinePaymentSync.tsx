'use client';

// ─────────────────────────────────────────────────────────────────────────────
// Rejeu des paiements clients en attente — Customer Payment Recovery
//
// Monté une seule fois dans l'AppShell. Il rejoue les paiements en attente dès
// que la connexion revient, en série : chaque paiement est vérifié côté serveur
// et le clientRef garantit l'idempotence (jamais deux paiements pour un même
// rejeu).
//
// La bannière n'apparaît que s'il y a réellement quelque chose en attente.
// ─────────────────────────────────────────────────────────────────────────────

import { useCallback, useEffect, useRef, useState } from 'react';
import { CloudOff, Loader2, RefreshCw } from 'lucide-react';
import { toast } from 'sonner';
import {
  listPendingPayments,
  markAttempt,
  removePendingPayment,
  type PendingPayment,
} from '../../lib/sales/pending-payment';
import { replayPendingPayment } from '../../lib/sales/customer-payment';
import { screenMessage } from '../../lib/actionResult';

/** Au-delà, le paiement est probablement invalide. */
const MAX_ATTEMPTS = 5;

export function OfflinePaymentSync() {
  const [pending, setPending] = useState(0);
  const [syncing, setSyncing] = useState(false);

  const syncingRef = useRef(false);

  const refresh = useCallback(async () => {
    const queue = await listPendingPayments();
    setPending(queue.length);
  }, []);

  /** `manual` : geste du marchand — les paiements aux essais épuisés repartent aussi. */
  const flush = useCallback(async (manual: boolean = false) => {
    if (syncingRef.current || typeof navigator === 'undefined' || !navigator.onLine) return;

    const queue = await listPendingPayments();
    if (queue.length === 0) { setPending(0); return; }

    syncingRef.current = true;
    setSyncing(true);
    let replayed = 0;

    // Ordre de saisie : les paiements doivent repartir dans l'ordre de saisie.
    const ordered = [...queue].sort((a, b) => a.queuedAt.localeCompare(b.queuedAt));

    for (const entry of ordered) {
      if (!manual && entry.attempts >= MAX_ATTEMPTS) continue;
      try {
        const res = await replayPendingPayment(entry);
        if (res.settled) {
          await removePendingPayment(entry.clientRef);
          replayed++;
        } else if (res.reason === 'offline_queued') {
          // Réseau encore coupé : on s'arrête, la file reste intacte.
          await markAttempt(entry, 'Réseau coupé');
          break;
        } else {
          // Refus métier : ne pas retry, marquer comme échoué.
          await markAttempt(entry, res.reason);
        }
      } catch (e) {
        await markAttempt(entry, screenMessage(e, 'Erreur réseau'));
        break;
      }
    }

    syncingRef.current = false;
    setSyncing(false);
    await refresh();

    if (replayed > 0) {
      toast.success(
        replayed === 1
          ? '1 paiement client en attente rejoué.'
          : `${replayed} paiements clients en attente rejoués.`,
      );
    }
  }, [refresh]);

  useEffect(() => {
    refresh();
    flush();

    const onOnline = () => { flush(); };
    const onQueued = () => { refresh(); };

    window.addEventListener('online', onOnline);
    window.addEventListener('pp:payment-queued', onQueued);
    return () => {
      window.removeEventListener('online', onOnline);
      window.removeEventListener('pp:payment-queued', onQueued);
    };
  }, [flush, refresh]);

  if (pending === 0) return null;

  return (
    <div className="fixed bottom-4 left-1/2 z-40 flex max-w-[calc(100vw-2rem)] -translate-x-1/2 flex-col gap-2 rounded-2xl border border-amber-300 bg-amber-50 px-4 py-2.5 shadow-lg">
      <div className="flex items-center gap-3">
        <CloudOff className="h-4 w-4 shrink-0 text-amber-600" />
        <p className="text-sm text-amber-800">
          <b>{pending}</b> paiement client ann atant
        </p>
        <button
          onClick={() => flush(true)}
          disabled={syncing}
          className="min-h-touch min-w-touch inline-flex items-center gap-1.5 rounded-xl bg-amber-600 px-3 py-1.5 text-xs font-semibold text-white transition hover:bg-amber-700 disabled:opacity-60"
        >
          {syncing ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <RefreshCw className="h-3.5 w-3.5" />}
          {syncing ? 'Ap sinkronize…' : 'Sinkronize'}
        </button>
      </div>
    </div>
  );
}
