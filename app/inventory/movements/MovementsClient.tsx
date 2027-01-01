'use client';

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Search,
  RotateCcw,
  ArrowDownRight,
  ArrowUpRight,
  ArrowLeftRight,
  ArrowRight,
  SlidersHorizontal,
  Package,
  AlertTriangle,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  X,
  Clock,
  Warehouse as WarehouseIcon,
  FileText,
  Loader2,
  Inbox,
  History,
} from 'lucide-react';
import {
  getMovementCenter,
  type MovementCenterResult,
  type MovementCenterItem,
  type MovementCategory,
  type WarehouseOption,
} from '../../actions/movements';
import { screenMessage } from '../../../lib/actionResult';

// ── Présentation ──────────────────────────────────────────────────────────────

const CATEGORY_META: Record<string, { label: string; color: string; bg: string; Icon: any }> = {
  sale:       { label: 'Vente',       color: '#DC2626', bg: '#FDECEC', Icon: ArrowDownRight },
  purchase:   { label: 'Achat',       color: '#059669', bg: '#D1FAE5', Icon: ArrowUpRight },
  adjustment: { label: 'Ajustement',  color: '#B45309', bg: '#FDF3E4', Icon: SlidersHorizontal },
  transfer:   { label: 'Transfert',   color: '#0D9488', bg: '#CCFBF1', Icon: ArrowLeftRight },
  return:     { label: 'Retour',      color: '#7C3AED', bg: '#EDE9FE', Icon: RotateCcw },
  other:      { label: 'Autre',       color: '#475569', bg: '#F1F5F9', Icon: Package },
};

const TYPE_OPTIONS: { value: MovementCategory; label: string }[] = [
  { value: 'all', label: 'Tous les types' },
  { value: 'sale', label: 'Ventes' },
  { value: 'purchase', label: 'Achats' },
  { value: 'adjustment', label: 'Ajustements' },
  { value: 'transfer', label: 'Transferts' },
  { value: 'return', label: 'Retours' },
];

const PERIOD_OPTIONS = [
  { value: 'all', label: 'Toute période', days: null as number | null },
  { value: '7', label: '7 derniers jours', days: 7 },
  { value: '30', label: '30 derniers jours', days: 30 },
  { value: '90', label: '90 derniers jours', days: 90 },
];

const PAGE_SIZE = 10;

function fmtDateTime(iso: string) {
  return new Date(iso).toLocaleString('fr-HT', {
    day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit',
  });
}

function fmtDateShort(iso: string) {
  return new Date(iso).toLocaleDateString('fr-HT', { day: '2-digit', month: 'short', year: 'numeric' });
}

function refLabel(t: MovementCenterItem): string {
  switch (t.reference_type) {
    case 'sale': return 'Vente';
    case 'purchase': return 'Achat';
    case 'stock_transfer': return 'Transfert';
    case 'adjustment': return 'Ajustement';
    case 'return': return 'Retour';
    default: return t.reference_type ? t.reference_type : 'Opération';
  }
}

function shortId(id: string | null) {
  return id ? id.slice(0, 8) : '—';
}

// ── Composant principal ──────────────────────────────────────────────────────

export function MovementsClient({
  initialData,
  warehouses,
}: {
  initialData: MovementCenterResult | null;
  warehouses: WarehouseOption[];
}) {
  const [data, setData] = useState<MovementCenterResult | null>(initialData);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');

  // Filtres (état d'entrée immédiat + recherche débouncée)
  const [searchInput, setSearchInput] = useState('');
  const [search, setSearch] = useState('');
  const [category, setCategory] = useState<MovementCategory>('all');
  const [warehouseId, setWarehouseId] = useState('all');
  const [period, setPeriod] = useState('all');
  const [direction, setDirection] = useState<'all' | 'in' | 'out'>('all');
  const [page, setPage] = useState(1);

  const [selected, setSelected] = useState<MovementCenterItem | null>(null);
  const firstRun = useRef(true);

  // Debounce recherche
  useEffect(() => {
    const h = setTimeout(() => {
      setSearch(searchInput.trim());
      setPage(1);
    }, 350);
    return () => clearTimeout(h);
  }, [searchInput]);

  const days = useMemo(
    () => PERIOD_OPTIONS.find(p => p.value === period)?.days ?? null,
    [period],
  );

  const hasActiveFilters =
    search !== '' || category !== 'all' || warehouseId !== 'all' ||
    period !== 'all' || direction !== 'all';

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const result = await getMovementCenter({
        search,
        category,
        warehouseId: warehouseId === 'all' ? null : warehouseId,
        days,
        direction: direction === 'all' ? null : direction,
        page,
        pageSize: PAGE_SIZE,
      });
      setData(result);
    } catch (e) {
      setError(screenMessage(e, 'Impossible de charger les mouvements.'));
    } finally {
      setLoading(false);
    }
  }, [search, category, warehouseId, days, direction, page]);

  // Rechargement à chaque changement de filtre/page (sauf le rendu initial serveur)
  useEffect(() => {
    if (firstRun.current) {
      firstRun.current = false;
      return;
    }
    void load();
  }, [load]);

  function resetFilters() {
    setSearchInput('');
    setSearch('');
    setCategory('all');
    setWarehouseId('all');
    setPeriod('all');
    setDirection('all');
    setPage(1);
  }

  const summary = data?.summary;
  const items = data?.items ?? [];
  const pagination = data?.pagination ?? { page: 1, pageSize: PAGE_SIZE, totalCount: 0, totalPages: 1 };

  const kpis = [
    {
      label: 'Mouvements',
      value: summary ? String(summary.totalCount) : '—',
      icon: History, color: '#1D4ED8', bg: '#EAF0FD',
    },
    {
      label: 'Quantité entrée',
      value: summary ? `+${summary.totalIn}` : '—',
      icon: ArrowUpRight, color: '#059669', bg: '#D1FAE5',
    },
    {
      label: 'Quantité sortie',
      value: summary ? `−${summary.totalOut}` : '—',
      icon: ArrowDownRight, color: '#DC2626', bg: '#FDECEC',
    },
    {
      label: 'Dernier mouvement',
      value: summary?.lastMovementAt ? fmtDateShort(summary.lastMovementAt) : '—',
      icon: Clock, color: '#B45309', bg: '#FDF3E4',
    },
  ];

  return (
    <div className="space-y-5">
      {/* Erreur de chargement */}
      {error && (
        <div className="rounded-xl bg-red-50 border border-red-200 px-5 py-3 text-sm text-red-700 flex items-center gap-2">
          <AlertTriangle size={16} className="shrink-0" />
          <span className="flex-1">{error}</span>
          <button onClick={() => void load()} className="font-semibold underline underline-offset-2">
            Réessayer
          </button>
        </div>
      )}

      {/* KPI */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-4">
        {kpis.map(k => (
          <div key={k.label} className="rounded-2xl bg-white border border-slate-200 p-4 sm:p-5">
            <div className="flex items-center justify-between mb-2 sm:mb-3">
              <span className="text-[11px] sm:text-xs font-medium text-slate-500 uppercase tracking-wide">{k.label}</span>
              <div className="rounded-lg p-1.5 sm:p-2" style={{ background: k.bg }}>
                <k.icon size={15} style={{ color: k.color }} />
              </div>
            </div>
            <p className="text-lg sm:text-2xl font-semibold text-slate-800 truncate">{k.value}</p>
          </div>
        ))}
      </div>

      {/* Bandeau transferts (distinction comptable) */}
      {summary && summary.transferCount > 0 && (
        <div className="rounded-xl bg-teal-50 border border-teal-200 px-4 py-2.5 text-xs sm:text-sm text-teal-800 flex items-center gap-2 flex-wrap">
          <ArrowLeftRight size={15} className="shrink-0" />
          <span>
            <strong>{summary.transferCount}</strong> transfert{summary.transferCount > 1 ? 's' : ''}
            {' '}regroupé{summary.transferCount > 1 ? 's' : ''} en une opération
            ({summary.transferQty} unité{summary.transferQty > 1 ? 's' : ''} déplacée{summary.transferQty > 1 ? 's' : ''})
            — non compté comme entrée/sortie commerciale.
          </span>
        </div>
      )}

      {/* Filtres */}
      <div className="rounded-2xl bg-white border border-slate-200 p-4 space-y-3">
        <div className="flex flex-col lg:flex-row gap-3">
          <div className="relative flex-1">
            <Search size={15} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-slate-400 pointer-events-none" />
            <input
              value={searchInput}
              onChange={e => setSearchInput(e.target.value)}
              placeholder="Rechercher un produit ou un SKU…"
              className="w-full rounded-xl border border-slate-200 pl-10 pr-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
            />
          </div>
          <div className="grid grid-cols-2 sm:flex gap-2">
            <FilterSelect value={category} onChange={v => { setCategory(v as MovementCategory); setPage(1); }} options={TYPE_OPTIONS} ariaLabel="Type de mouvement" />
            <FilterSelect
              value={warehouseId}
              onChange={v => { setWarehouseId(v); setPage(1); }}
              ariaLabel="Entrepôt"
              options={[{ value: 'all', label: 'Tous entrepôts' }, ...warehouses.map(w => ({ value: w.id, label: w.name }))]}
            />
            <FilterSelect
              value={period}
              onChange={v => { setPeriod(v); setPage(1); }}
              ariaLabel="Période"
              options={PERIOD_OPTIONS.map(p => ({ value: p.value, label: p.label }))}
            />
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          {/* Segmented direction */}
          <div className="inline-flex rounded-xl bg-slate-100 p-1">
            {([
              { v: 'all', label: 'Tous' },
              { v: 'in', label: 'Entrées' },
              { v: 'out', label: 'Sorties' },
            ] as const).map(opt => (
              <button
                key={opt.v}
                type="button"
                onClick={() => { setDirection(opt.v); setPage(1); }}
                className={`rounded-lg px-3.5 py-1.5 text-xs font-medium transition ${
                  direction === opt.v ? 'bg-white text-slate-800 shadow-sm' : 'text-slate-500 hover:text-slate-700'
                }`}
              >
                {opt.label}
              </button>
            ))}
          </div>

          {hasActiveFilters && (
            <button
              type="button"
              onClick={resetFilters}
              className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 px-3.5 py-2 text-xs font-medium text-slate-600 hover:bg-slate-50 transition"
            >
              <RotateCcw size={13} />
              Réinitialiser
            </button>
          )}

          {loading && (
            <span className="inline-flex items-center gap-1.5 text-xs text-slate-400 ml-auto">
              <Loader2 size={13} className="animate-spin" />
              Chargement…
            </span>
          )}
        </div>
      </div>

      {/* Contenu */}
      {loading && items.length === 0 ? (
        <LoadingState />
      ) : !error && items.length === 0 ? (
        <EmptyState hasFilters={hasActiveFilters} onReset={resetFilters} />
      ) : (
        <>
          {/* Table desktop */}
          <div className="hidden md:block rounded-2xl bg-white border border-slate-200 overflow-hidden">
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="border-b border-slate-200 bg-slate-50">
                    {['Date', 'Produit', 'Type', 'Quantité', 'Entrepôt', 'Référence', 'Statut'].map(h => (
                      <th key={h} className="px-4 py-3 text-left text-xs font-semibold uppercase tracking-wide text-slate-500 whitespace-nowrap">
                        {h}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {items.map(t => {
                    const meta = CATEGORY_META[t.category] ?? CATEGORY_META.other;
                    return (
                      <tr
                        key={t.item_id}
                        onClick={() => setSelected(t)}
                        className="hover:bg-slate-50 cursor-pointer transition-colors"
                      >
                        <td className="px-4 py-3 text-xs text-slate-500 whitespace-nowrap">{fmtDateTime(t.created_at)}</td>
                        <td className="px-4 py-3 font-medium text-slate-800 max-w-[200px]">
                          <span className="truncate block">{t.product_name}</span>
                          {t.sku && <span className="text-[11px] text-slate-400 font-normal">{t.sku}</span>}
                        </td>
                        <td className="px-4 py-3 whitespace-nowrap">
                          <TypeBadge category={t.category} />
                        </td>
                        <td className="px-4 py-3 whitespace-nowrap">
                          <QtyValue t={t} />
                        </td>
                        <td className="px-4 py-3 text-slate-600 text-xs max-w-[180px]">
                          <WarehouseCell t={t} />
                        </td>
                        <td className="px-4 py-3 whitespace-nowrap">
                          <RefCell t={t} />
                        </td>
                        <td className="px-4 py-3 whitespace-nowrap">
                          <span className="inline-flex items-center gap-1 rounded-full bg-emerald-50 text-emerald-700 px-2.5 py-0.5 text-[11px] font-medium">
                            <CheckCircle2 size={12} />
                            Comptabilisé
                          </span>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>

          {/* Cartes mobile */}
          <div className="md:hidden space-y-3">
            {items.map(t => {
              const meta = CATEGORY_META[t.category] ?? CATEGORY_META.other;
              return (
                <button
                  key={t.item_id}
                  type="button"
                  onClick={() => setSelected(t)}
                  className="w-full text-left rounded-2xl bg-white border border-slate-200 p-4 active:bg-slate-50 transition"
                >
                  <div className="flex items-start justify-between gap-3">
                    <div className="min-w-0">
                      <p className="font-medium text-sm text-slate-800 truncate">{t.product_name}</p>
                      <p className="text-[11px] text-slate-400 mt-0.5">{fmtDateTime(t.created_at)}</p>
                    </div>
                    <QtyValue t={t} />
                  </div>
                  <div className="mt-2.5 flex items-center gap-2 flex-wrap">
                    <TypeBadge category={t.category} />
                    <span className="text-[11px] text-slate-500 inline-flex items-center gap-1 min-w-0">
                      <WarehouseIcon size={12} className="shrink-0" />
                      <span className="truncate"><WarehouseCell t={t} inline /></span>
                    </span>
                  </div>
                </button>
              );
            })}
          </div>

          {/* Pagination */}
          <div className="flex flex-col sm:flex-row items-center justify-between gap-3">
            <p className="text-xs text-slate-500 order-2 sm:order-1">
              {pagination.totalCount === 0
                ? 'Aucun résultat'
                : `Page ${pagination.page} / ${pagination.totalPages} · ${pagination.totalCount} mouvement${pagination.totalCount > 1 ? 's' : ''}`}
            </p>
            <div className="flex items-center gap-2 order-1 sm:order-2">
              <button
                type="button"
                onClick={() => setPage(p => Math.max(1, p - 1))}
                disabled={page <= 1 || loading}
                className="inline-flex items-center gap-1 rounded-xl border border-slate-200 px-3 py-2 text-xs font-medium text-slate-600 hover:bg-slate-50 disabled:opacity-40 transition"
              >
                <ChevronLeft size={14} />
                Précédent
              </button>
              <button
                type="button"
                onClick={() => setPage(p => Math.min(pagination.totalPages, p + 1))}
                disabled={page >= pagination.totalPages || loading}
                className="inline-flex items-center gap-1 rounded-xl border border-slate-200 px-3 py-2 text-xs font-medium text-slate-600 hover:bg-slate-50 disabled:opacity-40 transition"
              >
                Suivant
                <ChevronRight size={14} />
              </button>
            </div>
          </div>
        </>
      )}

      {/* Panneau de détails */}
      <AnimatePresence>
        {selected && (
          <MovementDetail
            item={selected}
            onClose={() => setSelected(null)}
          />
        )}
      </AnimatePresence>
    </div>
  );
}

// ── Sous-composants ──────────────────────────────────────────────────────────

function FilterSelect({
  value, onChange, options, ariaLabel,
}: {
  value: string;
  onChange: (v: string) => void;
  options: { value: string; label: string }[];
  ariaLabel: string;
}) {
  return (
    <select
      value={value}
      onChange={e => onChange(e.target.value)}
      aria-label={ariaLabel}
      className="rounded-xl border border-slate-200 px-3 py-2.5 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-primary/30 transition max-w-[180px] truncate"
    >
      {options.map(o => (
        <option key={o.value} value={o.value}>{o.label}</option>
      ))}
    </select>
  );
}

function TypeBadge({ category }: { category: string }) {
  const meta = CATEGORY_META[category] ?? CATEGORY_META.other;
  return (
    <span
      className="inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-[11px] font-semibold whitespace-nowrap"
      style={{ background: meta.bg, color: meta.color }}
    >
      <meta.Icon size={12} />
      {meta.label}
    </span>
  );
}

function QtyValue({ t }: { t: MovementCenterItem }) {
  if (t.category === 'transfer') {
    return (
      <span className="inline-flex items-center gap-1 text-sm font-bold text-teal-600 whitespace-nowrap">
        <ArrowLeftRight size={14} />
        {t.quantity}
      </span>
    );
  }
  const positive = t.direction === 'in';
  return (
    <span
      className="inline-flex items-center gap-0.5 text-sm font-bold whitespace-nowrap"
      style={{ color: positive ? '#059669' : '#DC2626' }}
    >
      {positive ? <ArrowUpRight size={14} /> : <ArrowDownRight size={14} />}
      {positive ? '+' : '−'}{t.quantity}
    </span>
  );
}

function WarehouseCell({ t, inline }: { t: MovementCenterItem; inline?: boolean }) {
  if (t.category === 'transfer') {
    return (
      <span className={inline ? '' : 'block'}>
        <span className="font-medium text-slate-700">{t.source_warehouse_name ?? '—'}</span>
        <ArrowRight size={11} className="inline mx-1 text-slate-400" />
        <span className="font-medium text-slate-700">{t.dest_warehouse_name ?? '—'}</span>
      </span>
    );
  }
  return <span>{t.warehouse_name ?? 'Entrepôt inconnu'}</span>;
}

function RefCell({ t }: { t: MovementCenterItem }) {
  return (
    <span className="inline-flex flex-col">
      <span className="text-xs font-medium text-slate-700">{refLabel(t)}</span>
      <span className="text-[11px] text-slate-400 font-mono">{shortId(t.reference_id)}</span>
    </span>
  );
}

function LoadingState() {
  return (
    <div className="rounded-2xl bg-white border border-slate-200 p-6 space-y-3">
      {Array.from({ length: 6 }).map((_, i) => (
        <div key={i} className="h-12 rounded-xl bg-slate-100 animate-pulse" />
      ))}
    </div>
  );
}

function EmptyState({ hasFilters, onReset }: { hasFilters: boolean; onReset: () => void }) {
  return (
    <div className="rounded-2xl bg-white border border-slate-200 flex flex-col items-center justify-center py-16 px-6 text-center">
      <div className="rounded-2xl bg-slate-50 p-4 mb-4">
        <Inbox size={36} className="text-slate-300" />
      </div>
      <p className="text-slate-700 font-medium text-sm">
        {hasFilters ? 'Aucun mouvement ne correspond à vos filtres.' : 'Aucun mouvement de stock pour le moment.'}
      </p>
      <p className="text-slate-400 text-xs mt-1 max-w-sm">
        {hasFilters
          ? 'Essayez d’élargir la période, de changer de type ou de réinitialiser les filtres.'
          : 'Les ventes, achats, ajustements et transferts apparaîtront ici automatiquement.'}
      </p>
      {hasFilters && (
        <button
          type="button"
          onClick={onReset}
          className="mt-4 inline-flex items-center gap-2 rounded-xl bg-primary px-4 py-2.5 text-sm font-semibold text-white hover:bg-primary-h transition"
        >
          <RotateCcw size={14} />
          Réinitialiser les filtres
        </button>
      )}
    </div>
  );
}

// ── Panneau de détails ────────────────────────────────────────────────────────

function MovementDetail({ item, onClose }: { item: MovementCenterItem; onClose: () => void }) {
  const meta = CATEGORY_META[item.category] ?? CATEGORY_META.other;
  const isTransfer = item.category === 'transfer';

  return (
    <motion.div
      className="fixed inset-0 z-50 flex items-end sm:items-center justify-center sm:p-4"
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
    >
      <div className="absolute inset-0 bg-black/40 backdrop-blur-sm" onClick={onClose} />
      <motion.div
        initial={{ y: 40, opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: 40, opacity: 0 }}
        transition={{ type: 'spring', damping: 28, stiffness: 320 }}
        className="relative w-full sm:max-w-md bg-white rounded-t-2xl sm:rounded-2xl shadow-2xl max-h-[88vh] overflow-y-auto"
      >
        <div className="sticky top-0 bg-white border-b border-slate-200 px-6 py-4 flex items-center justify-between rounded-t-2xl">
          <div className="flex items-center gap-3">
            <div className="rounded-xl p-2" style={{ background: meta.bg }}>
              <meta.Icon size={18} style={{ color: meta.color }} />
            </div>
            <div>
              <h3 className="text-base font-semibold text-slate-800">Détail du mouvement</h3>
              <p className="text-xs text-slate-500">{meta.label}</p>
            </div>
          </div>
          <button
            onClick={onClose}
            className="min-h-touch min-w-touch inline-flex items-center justify-center rounded-lg p-1.5 hover:bg-slate-100 transition"
            aria-label="Fermer"
          >
            <X size={18} className="text-slate-500" />
          </button>
        </div>

        <div className="p-6 space-y-1">
          <DetailRow icon={Package} label="Produit" value={item.product_name ?? '—'} />
          {item.sku && <DetailRow icon={FileText} label="SKU" value={item.sku} />}
          <DetailRow
            icon={SlidersHorizontal}
            label="Type d’opération"
            value={meta.label}
          />
          <DetailRow
            icon={ArrowLeftRight}
            label="Quantité"
            value={
              isTransfer
                ? `${item.quantity} unité(s) transférée(s)`
                : `${item.direction === 'in' ? '+' : '−'}${item.quantity} unité(s)`
            }
          />

          {isTransfer ? (
            <>
              <DetailRow icon={WarehouseIcon} label="Entrepôt source" value={item.source_warehouse_name ?? '—'} />
              <DetailRow icon={WarehouseIcon} label="Entrepôt destination" value={item.dest_warehouse_name ?? '—'} />
            </>
          ) : (
            <DetailRow icon={WarehouseIcon} label="Entrepôt" value={item.warehouse_name ?? '—'} />
          )}

          <DetailRow icon={FileText} label="Référence" value={`${refLabel(item)} · ${shortId(item.reference_id)}`} mono />
          {item.reference_id && (
            <DetailRow icon={FileText} label="ID complet" value={item.reference_id} mono small />
          )}
          <DetailRow icon={Clock} label="Date" value={fmtDateTime(item.created_at)} />
          {item.notes && <DetailRow icon={FileText} label="Note" value={item.notes} />}

          <div className="pt-3">
            <span className="inline-flex items-center gap-1.5 rounded-full bg-emerald-50 text-emerald-700 px-3 py-1 text-xs font-medium">
              <CheckCircle2 size={13} />
              Mouvement comptabilisé dans le grand livre des stocks
            </span>
          </div>
        </div>
      </motion.div>
    </motion.div>
  );
}

function DetailRow({
  icon: Icon, label, value, mono, small,
}: {
  icon: any; label: string; value: string; mono?: boolean; small?: boolean;
}) {
  return (
    <div className="flex items-start justify-between gap-4 py-2.5 border-b border-slate-100 last:border-0">
      <span className="inline-flex items-center gap-1.5 text-xs font-medium text-slate-400 uppercase tracking-wide shrink-0 pt-0.5">
        <Icon size={13} />
        {label}
      </span>
      <span className={`text-right text-slate-800 break-words ${small ? 'text-[11px]' : 'text-sm'} ${mono ? 'font-mono text-xs' : 'font-medium'}`}>
        {value}
      </span>
    </div>
  );
}
