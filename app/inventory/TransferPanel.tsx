'use client';

import { useMemo, useRef, useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import {
  ArrowLeftRight,
  X,
  AlertTriangle,
  CheckCircle2,
  Warehouse as WarehouseIcon,
  Package,
  ArrowRight,
  Search,
  History,
  Loader2,
} from 'lucide-react';
import {
  createTransfer,
  getTransferContext,
  getTransferHistory,
  type TransferContext,
  type TransferRecord,
  type Warehouse,
} from '../actions/inventory';
import { unwrap, screenMessage } from '../../lib/actionResult';

// ── Helpers ──────────────────────────────────────────────────────────────────

function fmtDate(iso: string) {
  return new Date(iso).toLocaleDateString('fr-HT', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

function shortRef(id: string) {
  return id ? id.slice(0, 8) : '—';
}

function newIdempotencyKey(): string {
  if (typeof crypto !== 'undefined' && 'randomUUID' in crypto) return crypto.randomUUID();
  // Repli très ancien navigateur (rare) : UUID v4 approximatif.
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
    const r = (Math.random() * 16) | 0;
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

// ── Modal de transfert (formulaire + confirmation explicite) ─────────────────

type TransferModalProps = {
  context: TransferContext;
  onClose: () => void;
  onSuccess: () => void;
};

function TransferModal({ context, onClose, onSuccess }: TransferModalProps) {
  const [sourceId, setSourceId] = useState('');
  const [destId, setDestId] = useState('');
  const [productId, setProductId] = useState('');
  const [qtyInput, setQtyInput] = useState('');
  const [note, setNote] = useState('');
  const [step, setStep] = useState<'form' | 'confirm'>('form');
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState('');
  // Clé stable pour CETTE intention de transfert : conservée entre les tentatives
  // réseau afin qu'un rejeu ne crée jamais deux transferts.
  const operationKeyRef = useRef<string>(newIdempotencyKey());
  const submitGuard = useRef(false);

  const qty = Math.floor(Number(qtyInput));
  const qtyValid = Number.isFinite(qty) && qty > 0;

  const stockOf = (warehouseId: string, prodId: string) =>
    context.stock.find(r => r.warehouse_id === warehouseId && r.product_id === prodId)?.quantity ?? 0;

  const sourceQty = productId && sourceId ? stockOf(sourceId, productId) : 0;
  const destQty = productId && destId ? stockOf(destId, productId) : 0;

  const sourceWh = context.warehouses.find(w => w.id === sourceId);
  const destWh = context.warehouses.find(w => w.id === destId);
  const product = context.products.find(p => p.id === productId);

  const sourceOptions = context.warehouses;
  const destOptions = context.warehouses.filter(w => w.id !== sourceId);

  // Produits ayant du stock dans l'entrepôt source (quantité réelle).
  const productOptions = useMemo(() => {
    if (!sourceId) return [];
    const qtyByProduct = new Map<string, number>();
    for (const r of context.stock) {
      if (r.warehouse_id !== sourceId) continue;
      qtyByProduct.set(r.product_id, (qtyByProduct.get(r.product_id) ?? 0) + r.quantity);
    }
    return context.products
      .map(p => ({ ...p, available: qtyByProduct.get(p.id) ?? 0 }))
      .sort((a, b) => b.available - a.available || a.name.localeCompare(b.name));
  }, [sourceId, context]);

  const formError = useMemo(() => {
    if (!sourceId) return 'Sélectionnez un entrepôt source.';
    if (!destId) return 'Sélectionnez un entrepôt destination.';
    if (sourceId === destId) return 'La source et la destination doivent être différentes.';
    if (!productId) return 'Sélectionnez un produit.';
    if (!qtyValid) return 'Quantité invalide (entier positif).';
    if (qty > sourceQty) return `Stock source insuffisant : ${sourceQty} disponible(s).`;
    return '';
  }, [sourceId, destId, productId, qtyValid, qty, sourceQty]);

  function goConfirm() {
    setError('');
    if (formError) {
      setError(formError);
      return;
    }
    setStep('confirm');
  }

  async function handleConfirm() {
    // Garde anti-double soumission (état + verrou synchrone).
    if (submitting || submitGuard.current) return;
    submitGuard.current = true;
    setSubmitting(true);
    setError('');
    try {
      unwrap(
        await createTransfer({
          source_warehouse_id: sourceId,
          dest_warehouse_id: destId,
          product_id: productId,
          quantity: qty,
          note: note.trim() || undefined,
          operation_key: operationKeyRef.current,
        }),
      );
      onSuccess();
      onClose();
    } catch (err: any) {
      setError(screenMessage(err, 'Le transfert a échoué. Réessayez.'));
      // En cas d'échec fonctionnel (ex: stock insuffisant), on revient au formulaire
      // pour laisser corriger, tout en conservant la même clé d'idempotence.
      setStep('form');
    } finally {
      setSubmitting(false);
      submitGuard.current = false;
    }
  }

  const inputCls =
    'w-full rounded-xl border border-slate-200 px-4 py-2.5 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-primary/30 transition disabled:bg-slate-50';
  const labelCls = 'block text-sm font-medium text-slate-700 mb-1.5';

  return (
    <motion.div
      className="fixed inset-0 z-50 flex items-center justify-center p-4"
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
    >
      <div className="absolute inset-0 bg-black/40 backdrop-blur-sm" onClick={submitting ? undefined : onClose} />
      <motion.div
        className="relative w-full max-w-lg rounded-2xl bg-white shadow-2xl max-h-[92vh] overflow-y-auto"
        initial={{ scale: 0.95, y: 20 }}
        animate={{ scale: 1, y: 0 }}
        exit={{ scale: 0.95, y: 20 }}
      >
        {/* Header */}
        <div className="flex items-center justify-between border-b border-slate-200 px-6 py-4 sticky top-0 bg-white rounded-t-2xl z-10">
          <div className="flex items-center gap-3">
            <div className="rounded-xl bg-emerald-50 p-2">
              <ArrowLeftRight size={18} className="text-emerald-600" />
            </div>
            <div>
              <h2 className="text-lg font-semibold text-slate-800">
                {step === 'form' ? 'Nouveau transfert' : 'Confirmer le transfert'}
              </h2>
              <p className="text-xs text-slate-500">
                {step === 'form'
                  ? 'Déplacez du stock entre deux entrepôts.'
                  : 'Vérifiez le résumé avant validation.'}
              </p>
            </div>
          </div>
          <button
            onClick={onClose}
            disabled={submitting}
            className="min-h-touch min-w-touch inline-flex items-center justify-center rounded-lg p-1.5 hover:bg-slate-100 transition-colors disabled:opacity-50"
            aria-label="Fermer"
          >
            <X size={18} className="text-slate-500" />
          </button>
        </div>

        <div className="p-6 space-y-4">
          {error && (
            <div className="rounded-lg bg-red-50 border border-red-200 px-4 py-2.5 text-sm text-red-700 flex items-start gap-2">
              <AlertTriangle size={15} className="mt-0.5 shrink-0" />
              <span>{error}</span>
            </div>
          )}

          {step === 'form' ? (
            <>
              {/* Source */}
              <div>
                <label className={labelCls}>Entrepôt source *</label>
                <div className="relative">
                  <WarehouseIcon size={15} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-slate-400 pointer-events-none" />
                  <select
                    value={sourceId}
                    onChange={e => {
                      setSourceId(e.target.value);
                      setProductId('');
                    }}
                    className={`${inputCls} pl-10 appearance-none`}
                  >
                    <option value="">Sélectionner l’entrepôt source…</option>
                    {sourceOptions.map(w => (
                      <option key={w.id} value={w.id}>{w.name}{w.is_default ? ' (principal)' : ''}</option>
                    ))}
                  </select>
                </div>
              </div>

              {/* Destination */}
              <div>
                <label className={labelCls}>Entrepôt destination *</label>
                <div className="relative">
                  <WarehouseIcon size={15} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-slate-400 pointer-events-none" />
                  <select
                    value={destId}
                    onChange={e => setDestId(e.target.value)}
                    disabled={!sourceId}
                    className={`${inputCls} pl-10 appearance-none`}
                  >
                    <option value="">Sélectionner la destination…</option>
                    {destOptions.map(w => (
                      <option key={w.id} value={w.id}>{w.name}{w.is_default ? ' (principal)' : ''}</option>
                    ))}
                  </select>
                </div>
              </div>

              {/* Produit */}
              <div>
                <label className={labelCls}>Produit *</label>
                <div className="relative">
                  <Package size={15} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-slate-400 pointer-events-none" />
                  <select
                    value={productId}
                    onChange={e => setProductId(e.target.value)}
                    disabled={!sourceId}
                    className={`${inputCls} pl-10 appearance-none`}
                  >
                    <option value="">
                      {sourceId ? 'Sélectionner un produit…' : 'Choisissez d’abord la source'}
                    </option>
                    {productOptions.map(p => (
                      <option key={p.id} value={p.id} disabled={p.available <= 0}>
                        {p.name} — {p.available} dispo
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              {/* Quantité */}
              <div>
                <label className={labelCls}>Quantité à transférer *</label>
                <input
                  type="number"
                  min={1}
                  max={sourceQty || undefined}
                  step={1}
                  inputMode="numeric"
                  value={qtyInput}
                  onChange={e => setQtyInput(e.target.value)}
                  placeholder="Ex. 10"
                  className={inputCls}
                />
                {productId && sourceId && (
                  <div className="mt-2 grid grid-cols-2 gap-2 text-xs">
                    <div className="rounded-lg bg-slate-50 border border-slate-200 px-3 py-2">
                      <span className="text-slate-500">Disponible source</span>
                      <p className="font-semibold text-slate-800 text-sm">{sourceQty} unité(s)</p>
                    </div>
                    <div className="rounded-lg bg-slate-50 border border-slate-200 px-3 py-2">
                      <span className="text-slate-500">Stock destination</span>
                      <p className="font-semibold text-slate-800 text-sm">{destQty} unité(s)</p>
                    </div>
                  </div>
                )}
              </div>

              {/* Note */}
              <div>
                <label className={labelCls}>Note (facultatif)</label>
                <textarea
                  value={note}
                  onChange={e => setNote(e.target.value)}
                  rows={2}
                  maxLength={500}
                  placeholder="Ex. Réapprovisionnement du comptoir…"
                  className={`${inputCls} resize-none`}
                />
              </div>

              {/* Résumé en direct */}
              {product && sourceWh && destWh && qtyValid && !formError && (
                <div className="rounded-xl bg-emerald-50/60 border border-emerald-200 px-4 py-3 text-sm text-emerald-900 space-y-1">
                  <p className="font-semibold">{product.name}</p>
                  <p className="flex flex-wrap items-center gap-1.5 text-emerald-800">
                    <span className="font-medium">{sourceWh.name}</span>
                    <ArrowRight size={14} />
                    <span className="font-medium">{destWh.name}</span>
                    <span className="ml-auto rounded-full bg-emerald-600 text-white px-2.5 py-0.5 text-xs font-bold">
                      {qty} unité{qty > 1 ? 's' : ''}
                    </span>
                  </p>
                </div>
              )}

              <div className="flex gap-3 pt-1">
                <button
                  type="button"
                  onClick={onClose}
                  disabled={submitting}
                  className="flex-1 rounded-xl border border-slate-200 px-4 py-2.5 text-sm font-medium text-slate-600 hover:bg-slate-50 transition disabled:opacity-50"
                >
                  Annuler
                </button>
                <button
                  type="button"
                  onClick={goConfirm}
                  className="flex-1 rounded-xl bg-primary px-4 py-2.5 text-sm font-semibold text-white hover:bg-primary-h transition"
                >
                  Continuer
                </button>
              </div>
            </>
          ) : (
            <>
              {/* Étape de confirmation explicite */}
              <div className="rounded-2xl border border-slate-200 divide-y divide-slate-100">
                <ConfirmRow label="Produit" value={product?.name ?? '—'} />
                <ConfirmRow label="Quantité" value={`${qty} unité${qty > 1 ? 's' : ''}`} strong />
                <ConfirmRow label="Source" value={sourceWh?.name ?? '—'} />
                <ConfirmRow label="Destination" value={destWh?.name ?? '—'} />
                <ConfirmRow
                  label="Stock source après"
                  value={`${Math.max(0, sourceQty - qty)} (avant : ${sourceQty})`}
                />
                <ConfirmRow
                  label="Stock dest. après"
                  value={`${destQty + qty} (avant : ${destQty})`}
                />
                {note.trim() && <ConfirmRow label="Note" value={note.trim()} />}
              </div>

              <div className="rounded-lg bg-amber-50 border border-amber-200 px-4 py-2.5 text-xs text-amber-800 flex items-start gap-2">
                <AlertTriangle size={14} className="mt-0.5 shrink-0" />
                <span>
                  Cette opération est atomique et tracée. Une fois confirmée, le stock est déplacé
                  immédiatement ; aucune double soumission n’est possible.
                </span>
              </div>

              <div className="flex gap-3 pt-1">
                <button
                  type="button"
                  onClick={() => setStep('form')}
                  disabled={submitting}
                  className="flex-1 rounded-xl border border-slate-200 px-4 py-2.5 text-sm font-medium text-slate-600 hover:bg-slate-50 transition disabled:opacity-50"
                >
                  Retour
                </button>
                <button
                  type="button"
                  onClick={handleConfirm}
                  disabled={submitting}
                  className="flex-1 inline-flex items-center justify-center gap-2 rounded-xl bg-emerald-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-emerald-700 transition disabled:opacity-60"
                >
                  {submitting && <Loader2 size={15} className="animate-spin" />}
                  {submitting ? 'Transfert…' : 'Confirmer le transfert'}
                </button>
              </div>
            </>
          )}
        </div>
      </motion.div>
    </motion.div>
  );
}

function ConfirmRow({ label, value, strong }: { label: string; value: string; strong?: boolean }) {
  return (
    <div className="flex items-start justify-between gap-4 px-4 py-3">
      <span className="text-xs font-medium uppercase tracking-wide text-slate-400 pt-0.5 shrink-0">{label}</span>
      <span className={`text-sm text-right ${strong ? 'font-bold text-emerald-700' : 'font-medium text-slate-800'}`}>
        {value}
      </span>
    </div>
  );
}

// ── Panneau principal (onglet Transferts) ────────────────────────────────────

type TransferPanelProps = {
  initialContext: TransferContext;
  initialTransfers: TransferRecord[];
};

export function TransferPanel({ initialContext, initialTransfers }: TransferPanelProps) {
  const [context, setContext] = useState<TransferContext>(initialContext);
  const [transfers, setTransfers] = useState<TransferRecord[]>(initialTransfers);
  const [modalOpen, setModalOpen] = useState(false);
  const [reloading, setReloading] = useState(false);
  const [banner, setBanner] = useState<{ kind: 'success' | 'error'; text: string } | null>(null);

  const [search, setSearch] = useState('');
  const [warehouseFilter, setWarehouseFilter] = useState('all');
  const [period, setPeriod] = useState<'all' | '7' | '30'>('all');

  async function reload() {
    setReloading(true);
    try {
      const [ctx, hist] = await Promise.all([getTransferContext(), getTransferHistory(50)]);
      setContext(ctx);
      setTransfers(hist);
    } catch {
      // Le rechargement est silencieux : les données initiales restent affichées.
    } finally {
      setReloading(false);
    }
  }

  function handleSuccess() {
    setBanner({ kind: 'success', text: 'Transfert effectué avec succès.' });
    void reload();
    // Le bandeau disparaît seul après quelques secondes.
    window.setTimeout(() => setBanner(null), 5000);
  }

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    const now = Date.now();
    const periodDays = period === '7' ? 7 : period === '30' ? 30 : null;
    return transfers.filter(t => {
      if (q && !t.product_name.toLowerCase().includes(q) && !t.source_name.toLowerCase().includes(q) && !t.dest_name.toLowerCase().includes(q)) {
        return false;
      }
      if (warehouseFilter !== 'all' && t.source_warehouse_id !== warehouseFilter && t.dest_warehouse_id !== warehouseFilter) {
        return false;
      }
      if (periodDays) {
        const ageDays = (now - new Date(t.created_at).getTime()) / 86_400_000;
        if (ageDays > periodDays) return false;
      }
      return true;
    });
  }, [transfers, search, warehouseFilter, period]);

  const warehouseName = (id: string) => context.warehouses.find(w => w.id === id)?.name ?? 'Entrepôt';

  return (
    <div className="space-y-5">
      {/* Bandeau de succès / erreur */}
      <AnimatePresence>
        {banner && (
          <motion.div
            initial={{ opacity: 0, y: -8 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -8 }}
            className={`rounded-xl border px-5 py-3 text-sm flex items-center gap-2 ${
              banner.kind === 'success'
                ? 'bg-emerald-50 border-emerald-200 text-emerald-700'
                : 'bg-red-50 border-red-200 text-red-700'
            }`}
          >
            {banner.kind === 'success' ? <CheckCircle2 size={16} /> : <AlertTriangle size={16} />}
            {banner.text}
          </motion.div>
        )}
      </AnimatePresence>

      {/* En-tête du module */}
      <div className="rounded-2xl bg-white border border-slate-200 p-6 flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex items-start gap-3">
          <div className="rounded-xl bg-emerald-50 p-2.5 shrink-0">
            <ArrowLeftRight size={20} className="text-emerald-600" />
          </div>
          <div>
            <h2 className="text-lg font-semibold text-slate-800">Transferts de stock</h2>
            <p className="text-sm text-slate-500">
              Déplacez des produits entre vos entrepôts et consultez l’historique.
            </p>
            <p className="mt-1 text-xs font-medium text-slate-400">
              {transfers.length} transfert{transfers.length > 1 ? 's' : ''} récent{transfers.length > 1 ? 's' : ''}
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={() => {
            setBanner(null);
            setModalOpen(true);
          }}
          disabled={context.warehouses.length < 2}
          title={context.warehouses.length < 2 ? 'Deux entrepôts sont nécessaires pour transférer.' : undefined}
          className="inline-flex items-center justify-center gap-2 rounded-xl bg-primary px-5 py-2.5 text-sm font-semibold text-white hover:bg-primary-h transition disabled:opacity-50 disabled:cursor-not-allowed shrink-0"
        >
          <ArrowLeftRight size={15} />
          Nouveau transfert
        </button>
      </div>

      {context.warehouses.length < 2 && (
        <div className="rounded-xl bg-amber-50 border border-amber-200 px-5 py-3 text-sm text-amber-800 flex items-center gap-2">
          <AlertTriangle size={15} className="shrink-0" />
          Au moins deux entrepôts sont nécessaires pour effectuer un transfert.
        </div>
      )}

      {/* Filtres historique */}
      {transfers.length > 0 && (
        <div className="rounded-2xl bg-white border border-slate-200 p-4 flex flex-col gap-3 md:flex-row md:items-center">
          <div className="relative flex-1">
            <Search size={15} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-slate-400 pointer-events-none" />
            <input
              value={search}
              onChange={e => setSearch(e.target.value)}
              placeholder="Rechercher un produit ou un entrepôt…"
              className="w-full rounded-xl border border-slate-200 pl-10 pr-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
            />
          </div>
          <div className="flex gap-2">
            <select
              value={warehouseFilter}
              onChange={e => setWarehouseFilter(e.target.value)}
              className="rounded-xl border border-slate-200 px-3 py-2.5 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-primary/30"
              aria-label="Filtrer par entrepôt"
            >
              <option value="all">Tous entrepôts</option>
              {context.warehouses.map(w => (
                <option key={w.id} value={w.id}>{w.name}</option>
              ))}
            </select>
            <select
              value={period}
              onChange={e => setPeriod(e.target.value as 'all' | '7' | '30')}
              className="rounded-xl border border-slate-200 px-3 py-2.5 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-primary/30"
              aria-label="Filtrer par période"
            >
              <option value="all">Toute période</option>
              <option value="7">7 derniers jours</option>
              <option value="30">30 derniers jours</option>
            </select>
          </div>
        </div>
      )}

      {/* Liste de l'historique */}
      {reloading && transfers.length === 0 ? (
        <div className="space-y-3">
          {Array.from({ length: 4 }).map((_, i) => (
            <div key={i} className="h-20 rounded-2xl bg-white border border-slate-200 animate-pulse" />
          ))}
        </div>
      ) : filtered.length === 0 ? (
        <div className="rounded-2xl bg-white border border-slate-200 flex flex-col items-center justify-center py-16 text-center px-6">
          <History size={36} className="text-slate-300 mb-3" />
          {transfers.length === 0 ? (
            <>
              <p className="text-slate-600 text-sm font-medium">Aucun transfert pour le moment.</p>
              <p className="text-slate-400 text-xs mt-1">
                Utilisez « Nouveau transfert » pour déplacer du stock entre entrepôts.
              </p>
            </>
          ) : (
            <p className="text-slate-500 text-sm">Aucun transfert ne correspond à vos filtres.</p>
          )}
        </div>
      ) : (
        <div className="space-y-3">
          {filtered.map((t, i) => (
            <motion.div
              key={t.id}
              initial={{ opacity: 0, y: 8 }}
              animate={{ opacity: 1, y: 0 }}
              transition={{ delay: Math.min(i * 0.03, 0.3) }}
              className="rounded-2xl bg-white border border-slate-200 px-5 py-4 flex items-center gap-4"
            >
              <div className="rounded-xl p-2.5 shrink-0 bg-emerald-50">
                <ArrowLeftRight size={18} className="text-emerald-600" />
              </div>
              <div className="flex-1 min-w-0">
                <div className="flex items-center gap-2 mb-1 flex-wrap">
                  <span className="font-medium text-sm text-slate-800 truncate">{t.product_name}</span>
                  <span className="rounded-full bg-emerald-50 text-emerald-700 px-2 py-0.5 text-[11px] font-semibold">
                    Terminé
                  </span>
                </div>
                <p className="text-xs text-slate-600 flex flex-wrap items-center gap-1.5">
                  <span className="font-medium text-slate-700">{t.source_name}</span>
                  <ArrowRight size={12} className="text-slate-400" />
                  <span className="font-medium text-slate-700">{t.dest_name}</span>
                </p>
                <p className="text-[11px] text-slate-400 mt-1">
                  {fmtDate(t.created_at)} · réf. {shortRef(t.id)}
                  {t.notes ? ` · ${t.notes}` : ''}
                </p>
              </div>
              <div className="text-right shrink-0">
                <p className="text-sm font-bold text-emerald-600">{t.quantity} un.</p>
              </div>
            </motion.div>
          ))}
        </div>
      )}

      {/* Modal */}
      <AnimatePresence>
        {modalOpen && (
          <TransferModal
            context={context}
            onClose={() => setModalOpen(false)}
            onSuccess={handleSuccess}
          />
        )}
      </AnimatePresence>
    </div>
  );
}
