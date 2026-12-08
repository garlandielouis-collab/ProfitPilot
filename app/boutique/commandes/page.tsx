'use client';

import { useEffect, useRef, useState, useTransition } from 'react';
import { listOrders, updateOrderStatus, type OrderRow } from '../../actions/boutique';
import { Package } from 'lucide-react';
import { unwrap, screenMessage  } from '../../../lib/actionResult';

const STATUSES = [
  { value: 'all',       label: 'Toutes',       color: 'bg-surface2 text-text2' },
  { value: 'pending',   label: 'En attente',   color: 'bg-warning-sub text-warning' },
  { value: 'confirmed', label: 'Confirmée',    color: 'bg-info-sub text-info' },
  { value: 'preparing', label: 'Préparation',  color: 'bg-info-sub text-info' },
  { value: 'shipped',   label: 'Expédiée',     color: 'bg-surface2 text-text2' },
  { value: 'delivered', label: 'Livrée',       color: 'bg-success-sub text-success' },
  { value: 'cancelled', label: 'Annulée',      color: 'bg-danger-sub text-danger' },
  { value: 'refunded',  label: 'Remboursée',   color: 'bg-surface2 text-text2' },
];

function statusInfo(s: string) { return STATUSES.find((x) => x.value === s) ?? STATUSES[0]; }
// La devise est celle de la commande (`orders.currency`) : une boutique en USD
// voyait ses totaux libellés « HTG ». HTG ne sert que de repli.
function fmt(n: number, currency?: string | null) { return new Intl.NumberFormat('fr-HT').format(n) + ' ' + (currency || 'HTG'); }
function relDate(iso: string) { return new Date(iso).toLocaleDateString('fr-FR', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }); }

// Une page de commandes ; « Charger plus » ajoute la suivante.
const PAGE_SIZE = 50;

function Spinner() { return <div className="h-4 w-4 animate-spin rounded-full border-2 border-slate-300 border-t-[#001F3F]" />; }

export default function CommandesPage() {
  const [orders,     setOrders]     = useState<OrderRow[]>([]);
  const [total,      setTotal]      = useState(0);
  const [status,     setStatus]     = useState('all');
  const [search,     setSearch]     = useState('');
  const [loading,    setLoading]    = useState(true);
  const [selected,   setSelected]   = useState<OrderRow | null>(null);
  const [updating,   startUpdating] = useTransition();
  const [newStatus,  setNewStatus]  = useState('');
  const [tracking,   setTracking]   = useState('');
  // Confirmer une commande crée la vente et décrémente le stock : l'opération
  // peut légitimement refuser (stock devenu insuffisant, produit supprimé du
  // catalogue). Sans cet état, le marchand cliquait et rien ne se passait.
  const [updateError, setUpdateError] = useState('');

  const [loadingMore, setLoadingMore] = useState(false);
  // Le filtre réellement appliqué, numéroté : « Charger plus » doit lire la même
  // liste (pas la recherche tapée mais non lancée), et une page arrivée après un
  // changement de filtre ne doit pas s'ajouter à la nouvelle liste.
  const applied = useRef({ id: 0, status: 'all', search: '' });

  function load(s: string, q: string, size = PAGE_SIZE) {
    applied.current = { id: applied.current.id + 1, status: s, search: q };
    setLoading(true);
    listOrders({ status: s !== 'all' ? s : undefined, search: q || undefined, limit: size })
      .then(({ orders: o, total: t }) => { setOrders(o); setTotal(t); })
      .finally(() => setLoading(false));
  }

  function loadMore() {
    const { id, status: s, search: q } = applied.current;
    setLoadingMore(true);
    listOrders({ status: s !== 'all' ? s : undefined, search: q || undefined, limit: PAGE_SIZE, offset: orders.length })
      .then(({ orders: more, total: t }) => {
        if (id !== applied.current.id) return;
        // Une commande arrivée entre-temps décale les pages d'un cran : sans ce
        // filtre, la dernière ligne déjà affichée reviendrait en double.
        setOrders((prev) => {
          const seen = new Set(prev.map((o) => o.id));
          return [...prev, ...more.filter((o) => !seen.has(o.id))];
        });
        setTotal(t);
      })
      .finally(() => setLoadingMore(false));
  }

  useEffect(() => { load(status, search); }, []);

  function handleFilter(s: string) { setStatus(s); load(s, search); }
  function handleSearch(e: React.FormEvent) { e.preventDefault(); load(status, search); }

  function handleUpdateStatus() {
    if (!selected || !newStatus) return;
    setUpdateError('');
    startUpdating(async () => {
      try {
        unwrap(await updateOrderStatus(selected.id, newStatus, tracking || undefined));
        setSelected(null);
        // Recharge autant de lignes qu'il y en avait : sans ça, mettre à jour une
        // commande de la page 3 renvoyait le marchand aux 50 premières.
        load(applied.current.status, applied.current.search, Math.max(PAGE_SIZE, orders.length));
      } catch (err) {
        // Le message vient du serveur et nomme le produit en cause
        // (« Stock insuffisant pour « Savon karité » : 2 en stock… ») : on le
        // montre tel quel, et la commande reste dans son statut précédent.
        setUpdateError(
          screenMessage(err, "La mise à jour n'a pas abouti."),
        );
      }
    });
  }

  return (
    <div className="mx-auto max-w-7xl px-4 py-6 pb-28 sm:px-6">
      <div className="mb-6 flex items-end justify-between gap-4">
        <div>
          <p className="text-note font-semibold uppercase tracking-wide text-muted">Boutique</p>
          <h1 className="mt-1 text-screen font-semibold text-primary">Commandes</h1>
          <p className="mt-1 text-body text-text2">{total} commande{total !== 1 ? 's' : ''} au total</p>
        </div>
      </div>

      {/* Status filters */}
      <div className="scrollbar-none mb-4 flex gap-2 overflow-x-auto pb-1">
        {STATUSES.map((s) => (
          <button key={s.value} onClick={() => handleFilter(s.value)} aria-pressed={status === s.value}
            className={`min-h-touch flex-shrink-0 rounded-pill px-4 text-note font-semibold transition ${status === s.value ? 'bg-primary text-white' : 'bg-white text-text2 shadow-card hover:bg-surface2'}`}>
            {s.label}
          </button>
        ))}
      </div>

      {/* Search */}
      <form onSubmit={handleSearch} className="mb-6 flex gap-2 rounded-surface bg-white p-3 shadow-card">
        <input
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          placeholder="Rechercher par numéro, nom, email…"
          className="min-h-touch min-w-0 flex-1 rounded-pill border border-border bg-surface px-4 text-body outline-none focus:border-primary/40"
        />
        <button type="submit" className="pressable min-h-touch rounded-pill bg-accent px-5 text-body font-semibold text-accent-ink transition hover:bg-accent-h">
          Rechercher
        </button>
      </form>

      {/* Table */}
      {loading ? (
        <div className="flex h-48 items-center justify-center"><Spinner /></div>
      ) : orders.length === 0 ? (
        <div className="flex h-48 flex-col items-center justify-center rounded-surface bg-white text-muted shadow-card">
          <Package className="mx-auto h-9 w-9 text-slate-300" strokeWidth={1.5} aria-hidden />
          <p className="mt-2 text-sm">Aucune commande trouvée.</p>
        </div>
      ) : (
        <>
        <div className="mb-3 grid gap-3 md:hidden">
          {orders.map((order) => {
            const si = statusInfo(order.status);
            return (
              <button
                key={order.id}
                type="button"
                onClick={() => { setSelected(order); setNewStatus(order.status); setTracking(order.tracking_number ?? ''); }}
                className="pressable w-full rounded-surface bg-white p-4 text-left shadow-card"
              >
                <span className="flex items-start justify-between gap-3">
                  <span>
                    <span className="block text-note font-semibold uppercase tracking-wide text-muted">{order.order_number}</span>
                    <span className="mt-1 block font-semibold text-primary">{order.customer_name}</span>
                  </span>
                  <span className={`rounded-pill px-3 py-1 text-note font-semibold ${si.color}`}>{si.label}</span>
                </span>
                <span className="mt-3 flex items-center justify-between gap-3 border-t border-border pt-3">
                  <span className="text-note text-muted">{relDate(order.created_at)}</span>
                  <span className="amount text-body font-semibold text-primary">{fmt(order.total, order.currency)}</span>
                </span>
              </button>
            );
          })}
        </div>
        <div className="hidden overflow-x-auto rounded-surface bg-white shadow-card md:block">
          <table className="w-full text-sm">
            <thead className="border-b border-border bg-surface text-note font-semibold uppercase tracking-wide text-muted">
              <tr>
                <th className="px-5 py-3 text-left">Commande</th>
                <th className="px-5 py-3 text-left">Client</th>
                <th className="px-5 py-3 text-left">Date</th>
                <th className="px-5 py-3 text-left">Total</th>
                <th className="px-5 py-3 text-left">Statut</th>
                <th className="px-5 py-3 text-left">Paiement</th>
                <th className="px-5 py-3" />
              </tr>
            </thead>
            <tbody className="divide-y divide-border">
              {orders.map((order) => {
                const si = statusInfo(order.status);
                return (
                  <tr key={order.id} className="cursor-pointer transition hover:bg-surface" onClick={() => { setSelected(order); setNewStatus(order.status); setTracking(order.tracking_number ?? ''); }}>
                    <td className="px-5 py-4 font-mono font-semibold text-primary">{order.order_number}</td>
                    <td className="px-5 py-4">
                      <p className="font-medium text-primary">{order.customer_name}</p>
                      <p className="text-xs text-slate-400">{order.customer_email}</p>
                    </td>
                    <td className="px-5 py-4 text-xs text-slate-500">{relDate(order.created_at)}</td>
                    <td className="amount px-5 py-4 font-semibold text-primary">{fmt(order.total, order.currency)}</td>
                    <td className="px-5 py-4">
                      <span className={`rounded-pill px-3 py-1 text-note font-semibold ${si.color}`}>{si.label}</span>
                    </td>
                    <td className="px-5 py-4">
                      <span className={`rounded-pill px-3 py-1 text-note font-semibold ${order.payment_status === 'paid' ? 'bg-success-sub text-success' : 'bg-warning-sub text-warning'}`}>
                        {order.payment_status === 'paid' ? 'Payé' : 'Impayé'}
                      </span>
                    </td>
                    <td className="px-5 py-4 text-right">
                      <svg className="h-4 w-4 text-slate-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M9 5l7 7-7 7" />
                      </svg>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>

        {/* La liste s'arrêtait à 50 sans le dire : au-delà, les commandes les
            plus anciennes étaient introuvables sans passer par la recherche. */}
        {orders.length < total && (
          <div className="mt-4 flex flex-col items-center gap-2">
            <p className="text-note text-muted">{orders.length} sur {total} affichées</p>
            <button
              onClick={loadMore}
              disabled={loadingMore}
              className="pressable flex min-h-action items-center gap-2 rounded-pill border border-border bg-white px-5 text-body font-semibold text-primary transition hover:bg-surface disabled:opacity-50"
            >
              {loadingMore && <Spinner />}
              Charger plus
            </button>
          </div>
        )}
        </>
      )}

      {/* Detail modal */}
      {selected && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-primary/50 p-4">
          <div className="max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-surface bg-white shadow-pop">
            <div className="flex items-center justify-between p-6 border-b border-slate-100">
              <div>
                <h2 className="text-lg font-bold text-primary">Commande {selected.order_number}</h2>
                <p className="text-xs text-slate-500">{relDate(selected.created_at)}</p>
              </div>
              <button onClick={() => setSelected(null)} className="text-slate-400 hover:text-slate-700">
                <svg className="h-5 w-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12" /></svg>
              </button>
            </div>

            <div className="p-6 space-y-5">
              {/* Customer */}
              <div className="rounded-xl bg-slate-50 p-4 text-sm space-y-1">
                <p><strong>Client :</strong> {selected.customer_name}</p>
                <p><strong>Email :</strong> {selected.customer_email}</p>
                {selected.customer_phone && <p><strong>Tél :</strong> {selected.customer_phone}</p>}
                {selected.shipping_address && (
                  <p><strong>Adresse :</strong> {(selected.shipping_address as any).line1}, {(selected.shipping_address as any).city}</p>
                )}
              </div>

              {/* Items */}
              <div>
                <p className="mb-2 text-xs font-semibold uppercase tracking-widest text-slate-400">Articles</p>
                {(selected.order_items ?? []).map((item) => (
                  <div key={item.id} className="flex items-center justify-between py-2 text-sm border-b border-slate-100 last:border-0">
                    <span className="text-slate-700">
                      {item.product_name} ×{item.quantity}
                      {/* Le lot d'où vient la ligne : c'est lui qui explique le
                          groupe et la remise. La base le garde en clair pour
                          cette raison exacte ; l'écran l'ignorait. */}
                      {item.bundle_name && (
                        <span className="ml-2 rounded-md bg-slate-100 px-1.5 py-0.5 text-xs text-slate-500">
                          Lot {item.bundle_name}
                        </span>
                      )}
                    </span>
                    <span className="font-bold text-slate-800">{fmt(item.total_price, selected.currency)}</span>
                  </div>
                ))}

                {/* Le décompte, seulement quand il y a quelque chose à
                    expliquer. Sans lui, une commande remisée montrait des
                    lignes d'articles et un total plus bas que leur somme :
                    le marchand ne pouvait pas savoir d'où venait l'écart. */}
                {(selected.discount_amount > 0 || selected.shipping_amount > 0) && (
                  <div className="mt-3 space-y-1 border-t border-slate-100 pt-3 text-sm text-slate-500">
                    <div className="flex justify-between">
                      <span>Sous-total</span>
                      <span>{fmt(selected.subtotal, selected.currency)}</span>
                    </div>
                    {selected.discount_amount > 0 && (
                      <div className="flex justify-between">
                        <span>
                          {selected.coupon_code ? `Code ${selected.coupon_code}` : 'Remise'}
                        </span>
                        <span>−{fmt(selected.discount_amount, selected.currency)}</span>
                      </div>
                    )}
                    {selected.shipping_amount > 0 && (
                      <div className="flex justify-between">
                        <span>Livraison</span>
                        <span>{fmt(selected.shipping_amount, selected.currency)}</span>
                      </div>
                    )}
                  </div>
                )}

                <div className="mt-3 flex justify-between text-sm font-bold text-slate-800 border-t border-slate-200 pt-3">
                  <span>Total</span>
                  <span>{fmt(selected.total, selected.currency)}</span>
                </div>
              </div>

              {/* Update status */}
              <div className="rounded-xl border border-slate-200 p-4 space-y-3">
                <p className="text-xs font-semibold uppercase tracking-widest text-slate-400">Changer le statut</p>
                <select className="min-h-touch w-full rounded-control border border-border bg-surface px-4 text-body outline-none" value={newStatus} onChange={(e) => setNewStatus(e.target.value)}>
                  {STATUSES.filter((s) => s.value !== 'all').map((s) => <option key={s.value} value={s.value}>{s.label}</option>)}
                </select>
                {(newStatus === 'shipped' || newStatus === 'delivered') && (
                  <input className="min-h-touch w-full rounded-control border border-border bg-surface px-4 text-body outline-none" placeholder="Numéro de suivi (optionnel)" value={tracking} onChange={(e) => setTracking(e.target.value)} />
                )}
                {updateError && (
                  <p role="alert" className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-700">
                    {updateError}
                  </p>
                )}
                <button onClick={handleUpdateStatus} disabled={updating}
                  className="pressable flex min-h-hero w-full items-center justify-center gap-2 rounded-pill bg-accent px-4 text-body font-semibold text-accent-ink transition hover:bg-accent-h disabled:opacity-50">
                  {updating && <Spinner />}
                  Mettre à jour
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
