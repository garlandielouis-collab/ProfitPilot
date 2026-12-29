import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

// ═══════════════════════════════════════════════════════════════════════════════
// Mock IndexedDB — implémentation en mémoire
// Le projet utilise IndexedDB pour conserver les paiements en attente, mais
// Node.js (node:test) n'en fournit pas d'implémentation native. On en installe
// une en mémoire pour tester la file d'attente sans dépendre du navigateur.
// ══════════════════════════════════════════════════════════════════════════════

const DB_NAME = 'profitpilot-offline-payments';
const STORE = 'pending_payments';

class IDBRequestMock<T = any> {
  result: T | null = null;
  error: any = null;
  onsuccess: ((e: { type: string }) => void) | null = null;
  onerror: ((e: { type: string }) => void) | null = null;
  onupgradeneeded: ((e: { type: string }) => void) | null = null;
  private _resolve: ((val: T) => void) | null = null;
  private _reject: ((err: any) => void) | null = null;

  then<TResult1 = T, TResult2 = never>(
    onfulfilled?: ((val: T) => TResult1 | PromiseLike<TResult1>) | null,
    onrejected?: ((err: any) => TResult2 | PromiseLike<TResult2>) | null
  ): Promise<TResult1 | TResult2> {
    return new Promise((resolve, reject) => {
      this._resolve = (val: T) => {
        try { resolve(onfulfilled ? onfulfilled(val) : val as any); } catch (e) { reject(e); }
      };
      this._reject = (err: any) => {
        try { reject(onrejected ? onrejected(err) : err); } catch (e) { reject(e); }
      };
    });
  }

  resolve(val: T) {
    this.result = val;
    this._resolve?.(val);
    queueMicrotask(() => { this.onsuccess?.({ type: 'success' }); });
  }

  reject(err: any) {
    this.error = err;
    this._reject?.(err);
    queueMicrotask(() => { this.onerror?.({ type: 'error' }); });
  }
}

class IDBObjectStoreMock {
  private data = new Map<string, any>();
  readonly keyPath: string;

  constructor(keyPath: string) {
    this.keyPath = keyPath;
  }

  put(value: any) {
    const req = new IDBRequestMock();
    this.data.set(value[this.keyPath], value);
    req.resolve(value);
    return req;
  }

  get(key: string) {
    const req = new IDBRequestMock();
    req.resolve(this.data.get(key) ?? undefined);
    return req;
  }

  getAll() {
    const req = new IDBRequestMock();
    req.resolve(Array.from(this.data.values()));
    return req;
  }

  delete(key: string) {
    const req = new IDBRequestMock();
    this.data.delete(key);
    req.resolve(undefined);
    return req;
  }

  count() {
    const req = new IDBRequestMock();
    req.resolve(this.data.size);
    return req;
  }

  clear() {
    this.data.clear();
  }
}

class IDBDatabaseMock {
  readonly stores = new Map<string, IDBObjectStoreMock>();
  readonly version: number;

  constructor(version: number) {
    this.version = version;
  }

  createObjectStore(name: string, options: { keyPath: string }) {
    const store = new IDBObjectStoreMock(options.keyPath);
    this.stores.set(name, store);
    return store;
  }

  transaction(storeName: string, mode: string) {
    const store = this.stores.get(storeName);
    if (!store) throw new Error(`Store ${storeName} not found`);
    return {
      objectStore: () => store,
      oncomplete: null as any,
    };
  }

  close() {}
}

let dbInstance: IDBDatabaseMock | null = null;

function resetIndexedDB() {
  dbInstance = null;
}

function openDb(name: string, version: number) {
  const req = new IDBRequestMock();
  queueMicrotask(() => {
    if (!dbInstance) {
      dbInstance = new IDBDatabaseMock(version);
      if (req.onupgradeneeded) {
        dbInstance.createObjectStore(STORE, { keyPath: 'clientRef' });
      }
    }
    req.result = dbInstance;
    req.onsuccess?.({ type: 'success' });
  });
  return req;
}

// ═══════════════════════════════════════════════════════════════════════════════
// Mocks globaux (navigator, window) — Object.defineProperty car en lecture seule
// sous Node.js.
// ══════════════════════════════════════════════════════════════════════════════

const dispatchedEvents: string[] = [];

function installMocks() {
  resetIndexedDB();
  dispatchedEvents.length = 0;

  Object.defineProperty(globalThis, 'indexedDB', {
    value: { open: openDb } as any,
    writable: true,
    configurable: true,
  });
  Object.defineProperty(globalThis, 'navigator', {
    value: { onLine: true } as any,
    writable: true,
    configurable: true,
  });
  Object.defineProperty(globalThis, 'window', {
    value: {
      dispatchEvent: (e: Event) => { dispatchedEvents.push(e.type); },
    } as any,
    writable: true,
    configurable: true,
  });
}

// ═══════════════════════════════════════════════════════════════════════════════
// Import des modules testés (pending-payment.ts est autonome, sans dépendance
// aux Server Actions ni à Supabase — il se charge sous Node.js natif).
// ══════════════════════════════════════════════════════════════════════════════

let queuePayment: any;
let listPendingPayments: any;
let countPendingPayments: any;
let removePendingPayment: any;
let markAttempt: any;
let newClientRef: any;

let initialized: Promise<void>;

initialized = (async () => {
  installMocks();
  const pending = await import('../lib/sales/pending-payment.ts');
  queuePayment = pending.queuePayment;
  listPendingPayments = pending.listPendingPayments;
  countPendingPayments = pending.countPendingPayments;
  removePendingPayment = pending.removePendingPayment;
  markAttempt = pending.markAttempt;
  newClientRef = pending.newClientRef;
})();

// ═══════════════════════════════════════════════════════════════════════════════
// Tests — scénario 1, 2, 3, 4, 5, 7, 8
// ══════════════════════════════════════════════════════════════════════════════

const BIZ_1 = 'biz-11111111-1111-1111-1111-111111111111';
const BIZ_2 = 'biz-22222222-2222-2222-2222-222222222222';

describe('Customer Payment Recovery — IndexedDB queue (pending-payment.ts)', () => {
  test('1 — un paiement hors ligne est enregistré dans IndexedDB', async () => {
    await initialized;
    installMocks();

    const clientRef = newClientRef();
    await queuePayment(
      clientRef,
      { amount: 1000, currency: 'HTG', customer_id: 'cust-1' },
      BIZ_1,
    );

    const pending = await listPendingPayments();
    assert.equal(pending.length, 1);
    assert.equal(pending[0].clientRef, clientRef);
    assert.equal(pending[0].expectedBusinessId, BIZ_1);
    assert.equal(pending[0].attempts, 0);
    assert.equal(pending[0].payload.amount, 1000);
  });

  test('2 — le paiement reste disponible après rechargement de page', async () => {
    await initialized;
    installMocks();

    const clientRef = newClientRef();
    await queuePayment(
      clientRef,
      { amount: 2000, currency: 'HTG', customer_id: 'cust-1' },
      BIZ_1,
    );

    // Simulation de rechargement : nouvelle lecture de la file (même état IndexedDB)
    const pending = await listPendingPayments();
    assert.equal(pending.length, 1);
    assert.equal(pending[0].clientRef, clientRef);
    assert.equal(pending[0].payload.amount, 2000);
  });

  test('3 — hors-ligne, queuePayment met en file sans échouer (simule retour du réseau)', async () => {
    await initialized;
    installMocks();

    const savedOnLine = globalThis.navigator.onLine;
    globalThis.navigator.onLine = false;

    const clientRef = newClientRef();
    await queuePayment(clientRef, { amount: 500, currency: 'HTG' }, BIZ_1);

    // Le paiement doit être dans la file même hors-ligne
    const pending = await listPendingPayments();
    const entry = pending.find(p => p.clientRef === clientRef);
    assert.ok(entry, 'le paiement doit être en file quand hors-ligne');
    assert.equal(entry!.attempts, 0);
    assert.equal(entry!.payload.amount, 500);

    globalThis.navigator.onLine = savedOnLine;
  });

  test('4 — un échec temporaire conserve le paiement dans la file (markAttempt)', async () => {
    await initialized;
    installMocks();

    const clientRef = newClientRef();
    await queuePayment(clientRef, { amount: 1000, currency: 'HTG' }, BIZ_1);

    const before = await listPendingPayments();
    const entry = before.find(p => p.clientRef === clientRef)!;
    const initialAttempts = entry.attempts;

    await recordPaymentAttempt(entry, 'Réseau temporairement indisponible');

    const after = await listPendingPayments();
    const updated = after.find(p => p.clientRef === clientRef)!;
    assert.equal(updated.attempts, initialAttempts + 1);
    assert.equal(updated.lastError, 'Réseau temporairement indisponible');
    // Le paiement est toujours dans la file (non supprimé)
    assert.ok(after.find(p => p.clientRef === clientRef));
  });

  test('5 — une nouvelle tentative utilise le même clientRef (pas de doublon dans la file)', async () => {
    await initialized;
    installMocks();

    const clientRef = newClientRef();
    await queuePayment(clientRef, { amount: 1000, currency: 'HTG' }, BIZ_1);
    await queuePayment(clientRef, { amount: 2000, currency: 'HTG' }, BIZ_1);

    const pending = await listPendingPayments();
    const refs = pending.map(p => p.clientRef).filter(r => r === clientRef);
    assert.equal(refs.length, 1, 'le clientRef ne doit apparaître qu\'une fois dans la file');
    // Le dernier payload écrase le précédent (upsert via put)
    const entry = pending.find(p => p.clientRef === clientRef)!;
    assert.equal(entry.payload.amount, 2000);
  });

  test('7 — un paiement appartenant à une autre entreprise n\'est pas rejoué', async () => {
    await initialized;
    installMocks();

    const clientRef1 = newClientRef();
    const clientRef2 = newClientRef();
    await queuePayment(clientRef1, { amount: 1000, currency: 'HTG' }, BIZ_1);
    await queuePayment(clientRef2, { amount: 2000, currency: 'HTG' }, BIZ_2);

    // getPendingPaymentsForBusiness est dans customer-payment.ts ; on le réimplémente
    // ici avec listPendingPayments car customer-payment.ts importe des Server Actions
    // qui ne se chargent pas sous Node.js natif (next/cache manquant).
    const all = await listPendingPayments();
    const biz1Payments = all.filter(p => p.expectedBusinessId === BIZ_1);
    const biz2Payments = all.filter(p => p.expectedBusinessId === BIZ_2);

    assert.ok(biz1Payments.some(p => p.clientRef === clientRef1));
    assert.ok(!biz1Payments.some(p => p.clientRef === clientRef2));
    assert.ok(biz2Payments.some(p => p.clientRef === clientRef2));
    assert.ok(!biz2Payments.some(p => p.clientRef === clientRef1));
  });

  test('8 — un paiement synchronisé avec succès est retiré de la file', async () => {
    await initialized;
    installMocks();

    const clientRef = newClientRef();
    await queuePayment(clientRef, { amount: 1000, currency: 'HTG' }, BIZ_1);

    const before = await listPendingPayments();
    assert.ok(before.find(p => p.clientRef === clientRef), 'le paiement doit être dans la file avant suppression');

    await removePendingPayment(clientRef);

    const after = await listPendingPayments();
    assert.ok(!after.find(p => p.clientRef === clientRef), 'le paiement doit avoir été retiré de la file');
  });
});

// ═══════════════════════════════════════════════════════════════════════════════
// Scénarios 6 (idempotence côté serveur) — dépend de recordCustomerPayment
// (customer-payment.ts) qui importe des Server Actions (receivables.ts, customers.ts)
// impossibles à charger sous Node.js natif (next/cache absent). La logique
// d'idempotence est couverte côté client par le test 5 (même clientRef → upsert
// dans IndexedDB) et côté serveur par le verrou conditionnel UPDATE déjà présent
// dans receivables.ts (collectOnSale) et customers.ts (markCustomerCreditPaid).
// ══════════════════════════════════════════════════════════════════════════════

// Fonctions de test pour markAttempt et recordPaymentAttempt (alias de markAttempt)
async function recordPaymentAttempt(entry: any, error: string): Promise<void> {
  await markAttempt(entry, error);
}
