'use client';

// ─────────────────────────────────────────────────────────────────────────────
// File d'attente des paiements clients — Customer Payment Recovery
//
// Un encaissement client saisi hors-ligne (ou avec une connexion instable)
// doit être conservé localement puis rejoué à la reconnexion, sans jamais
// créer de doublon. Chaque paiement porte un clientRef (clé d'idempotence)
// et un expectedBusinessId pour s'assurer qu'il n'est rejoué que sur
// l'entreprise qui l'a saisi.
//
// IndexedDB plutôt que localStorage : la file doit survivre à un onglet fermé,
// tenir plusieurs milliers d'entrées, et s'écrire de façon transactionnelle.
// ─────────────────────────────────────────────────────────────────────────────

const DB_NAME = 'profitpilot-offline-payments';
const DB_VERSION = 1;
const STORE = 'pending_payments';

export type PendingPayment = {
  /** Clé d'idempotence, aussi la clé primaire de la file. */
  clientRef: string;
  /** Entreprise qui a saisi le paiement — vérifiée avant rejeu. */
  expectedBusinessId: string;
  /** Payload exact attendu par l'action serveur de paiement. */
  payload: Record<string, unknown>;
  queuedAt: string;
  attempts: number;
  lastError?: string;
};

function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    if (typeof indexedDB === 'undefined') {
      reject(new Error('IndexedDB indisponible'));
      return;
    }
    const req = indexedDB.open(DB_NAME, DB_VERSION);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains(STORE)) {
        db.createObjectStore(STORE, { keyPath: 'clientRef' });
      }
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error ?? new Error('IndexedDB inaccessible'));
  });
}

function tx<T>(mode: IDBTransactionMode, run: (store: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  return openDb().then(
    (db) =>
      new Promise<T>((resolve, reject) => {
        const transaction = db.transaction(STORE, mode);
        const request = run(transaction.objectStore(STORE));
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error ?? new Error('Écriture impossible'));
        transaction.oncomplete = () => db.close();
      }),
  );
}

/** UUID v4 — `crypto.randomUUID` n'existe pas sur tous les WebView Android. */
export function newClientRef(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

/**
 * Met un paiement client en file d'attente. Le clientRef est la clé
 * d'idempotence : un même ref ne peut être mis en file qu'une fois.
 */
export async function queuePayment(
  clientRef: string,
  payload: Record<string, unknown>,
  expectedBusinessId: string,
): Promise<void> {
  await tx('readwrite', (store) =>
    store.put({
      clientRef,
      payload,
      expectedBusinessId,
      queuedAt: new Date().toISOString(),
      attempts: 0,
    } as PendingPayment),
  );
}

export async function listPendingPayments(): Promise<PendingPayment[]> {
  try {
    const all = await tx<PendingPayment[]>(
      'readonly',
      (store) => store.getAll() as IDBRequest<PendingPayment[]>,
    );
    return all ?? [];
  } catch {
    return [];
  }
}

export async function countPendingPayments(): Promise<number> {
  try {
    return await tx<number>('readonly', (store) => store.count());
  } catch {
    return 0;
  }
}

export async function removePendingPayment(clientRef: string): Promise<void> {
  await tx('readwrite', (store) => store.delete(clientRef) as unknown as IDBRequest<undefined>);
}

export async function markAttempt(entry: PendingPayment, error: string): Promise<void> {
  await tx('readwrite', (store) =>
    store.put({ ...entry, attempts: entry.attempts + 1, lastError: error } as PendingPayment),
  );
}
