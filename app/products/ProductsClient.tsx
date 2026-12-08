'use client';

import { useState, useCallback, useRef } from 'react';
import {
  getProductsAction,
  createProductAction,
  updateProductAction,
  deleteProductAction,
  type Product,
  type ProductPayload,
} from '../actions/products';
import { unwrap, screenMessage } from '../../lib/actionResult';
import { supabase } from '../../lib/supabaseClient';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Plus, Search, Edit2, Trash2, AlertTriangle, X,
  Upload, ImageIcon, Package, TrendingUp, Tag,
  ShoppingBag, BarChart2, CheckCircle,
  Calculator, ChevronDown, Sparkles, TrendingDown,
} from 'lucide-react';
import { useCompany } from '../../hooks/useCompany';
import { computeMargin, suggestSalePrice } from '../../lib/margin';
import { isExchangeRateSet, type CurrencyCode } from '../../lib/currency';
import { MarginCalculator } from '../../components/margin/MarginCalculator';
import { PriceSimulator } from '../../components/pricing/PriceSimulator';
import { useLanguage } from '../../components/LanguageWrapper';
import { csvFilename, downloadCsv, toCsv } from '../../lib/documents/csv';
import { usePermissions } from '../../hooks/usePermissions';
import { PRODUCT_LIBRARY, isLibraryImage, libraryMatch } from '../../lib/productLibrary';

// â”€â”€ helpers â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

const BUCKET = 'product-images';
const SUPABASE_URL = process.env.NEXT_PUBLIC_SUPABASE_URL!;

function publicUrl(path: string) {
  return `${SUPABASE_URL}/storage/v1/object/public/${BUCKET}/${path}`;
}

/**
 * Marge NETTE du produit : prix de vente − coût complet (achat converti +
 * livraison + emballage + autres) − commission plateforme.
 *
 * Passe par `lib/margin` pour qu'un seul chiffre fasse foi dans toute l'app —
 * l'ancien calcul « (vente − achat) / vente » ignorait les frais annexes et
 * le taux de change, et faisait donc croire à une marge qui n'existait pas.
 *
 * Le prix de vente est en HTG. Un prix d'achat dans une autre devise ne se
 * convertit qu'au taux SAISI (`rate`) : sans lui, `null` — marge non calculée,
 * jamais au taux 1 (défaut de la colonne) ni à 130.
 */
function calcMargin(p: Product, rate: number | null) {
  if (needsRate(p.currency) && rate === null) return null;
  return computeMargin({
    purchasePrice:     p.purchase_price,
    costCurrency:      (p.currency ?? 'HTG') as CurrencyCode,
    deliveryCost:      p.delivery_cost,
    packagingCost:     p.packaging_cost,
    otherCost:         p.other_cost,
    commissionPercent: p.commission_percent,
    salePrice:         p.sale_price,
    saleCurrency:      'HTG',
    // Taux saisi, ou coût déjà en HTG (convertCurrency ne lit alors pas le taux).
    exchangeRate:      rate ?? 1,
    displayCurrency:   'HTG',
  });
}

/** Le montant est-il dans une autre devise que celle de l'écran (HTG) ? */
function needsRate(currency: string | null | undefined): boolean {
  return (currency ?? 'HTG') !== 'HTG';
}

/** Montant converti en HTG au taux saisi, ou `null` si ce taux manque. */
function toHtg(amount: number, currency: string | null | undefined, rate: number | null): number | null {
  if (!needsRate(currency)) return amount;
  return rate === null ? null : amount * rate;
}

/** Montant dans SA devise (le dollar garde ses centimes). */
function fmtCur(n: number, currency: string | null | undefined) {
  const cur = currency ?? 'HTG';
  const digits = cur === 'HTG' ? 0 : 2;
  return `${new Intl.NumberFormat('fr-HT', { minimumFractionDigits: 0, maximumFractionDigits: digits }).format(n)} ${cur}`;
}

const RATE_LINK = '/settings';

/** Champs de frais annexes du formulaire produit, libellés en créole. */
function costFieldDefs(costCurrency: CurrencyCode) {
  return [
    { key: 'delivery_cost'         as const, label: `Livrezon (${costCurrency})`, step: '0.01' },
    { key: 'packaging_cost'        as const, label: `Anbalaj (${costCurrency})`,  step: '0.01' },
    { key: 'other_cost'            as const, label: `Lòt frè (${costCurrency})`,  step: '0.01' },
    { key: 'commission_percent'    as const, label: 'Komisyon (%)',               step: '0.1'  },
    { key: 'target_margin_percent' as const, label: 'Mòj vize (%)',               step: '1'    },
    { key: 'reorder_point'         as const, label: 'Sèy rekòmand',               step: '1'    },
  ];
}

function fmtHTG(n: number) {
  return new Intl.NumberFormat('fr-HT', { minimumFractionDigits: 0, maximumFractionDigits: 0 }).format(n);
}

// Le seuil vient du produit (Bonus 6) : 5 unités de riz et 5 téléviseurs ne
// représentent pas du tout le même risque de rupture.
function stockBadge(qty: number, reorderPoint = 5) {
  const threshold = reorderPoint > 0 ? reorderPoint : 5;
  if (qty === 0)          return { label: 'Rupture', cls: 'bg-danger-sub text-danger' };
  if (qty <= threshold)   return { label: 'Stock bas', cls: 'bg-warning-sub text-warning' };
  return { label: 'En stock', cls: 'bg-success-sub text-success' };
}

// â”€â”€ Image upload helper (client-side only) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

async function uploadProductImage(userId: string, productId: string, file: File): Promise<string> {
  const ext  = file.name.split('.').pop()?.toLowerCase() ?? 'jpg';
  const path = `${userId}/${productId}/photo.${ext}`;

  const { error } = await supabase.storage
    .from(BUCKET)
    .upload(path, file, { upsert: true, contentType: file.type });

  if (error) throw new Error(error.message);
  return publicUrl(path);
}

// â”€â”€ Skeleton â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

function SkeletonCard() {
  return (
    <div className="rounded-2xl border border-slate-200 bg-white overflow-hidden animate-pulse">
      <div className="aspect-square bg-slate-100" />
      <div className="p-4 space-y-2">
        <div className="h-4 w-3/4 rounded bg-slate-200" />
        <div className="h-3 w-1/2 rounded bg-slate-100" />
        <div className="h-5 w-2/3 rounded bg-slate-200 mt-3" />
      </div>
    </div>
  );
}

// â”€â”€ Image Upload Zone â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

function ImageUploadZone({
  currentUrl,
  onUpload,
  uploading,
  fromLibrary = false,
}: {
  currentUrl: string | null;
  onUpload: (file: File) => void;
  uploading: boolean;
  fromLibrary?: boolean;
}) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [dragging, setDragging] = useState(false);

  function handleDrop(e: React.DragEvent) {
    e.preventDefault();
    setDragging(false);
    const file = e.dataTransfer.files[0];
    if (file && file.type.startsWith('image/')) onUpload(file);
  }

  return (
    <div
      onClick={() => !uploading && inputRef.current?.click()}
      onDragOver={e => { e.preventDefault(); setDragging(true); }}
      onDragLeave={() => setDragging(false)}
      onDrop={handleDrop}
      className={`relative cursor-pointer rounded-xl border-2 border-dashed transition-all overflow-hidden
        ${dragging ? 'border-primary bg-slate-50' : 'border-slate-200 hover:border-primary hover:bg-slate-50'}
        ${uploading ? 'opacity-60 pointer-events-none' : ''}`}
      style={{ aspectRatio: '1 / 1' }}
    >
      <input
        ref={inputRef}
        type="file"
        accept="image/jpeg,image/png,image/webp,image/jpg"
        className="hidden"
        onChange={e => { const f = e.target.files?.[0]; if (f) onUpload(f); }}
      />

      {currentUrl ? (
        <>
          <img src={currentUrl} alt="Product" loading="lazy" decoding="async" className="w-full h-full object-cover" />
          {fromLibrary && (
            <span className="absolute bottom-1.5 left-1.5 rounded-full bg-white/90 px-2 py-0.5 text-note font-semibold text-slate-600 shadow-sm">
              Bibliyotèk
            </span>
          )}
          <div className="absolute inset-0 bg-black/40 opacity-0 hover:opacity-100 transition-opacity flex flex-col items-center justify-center gap-2">
            <Upload size={20} className="text-white" />
            <span className="text-white text-xs font-medium">Chanje foto</span>
          </div>
        </>
      ) : (
        <div className="flex flex-col items-center justify-center h-full gap-2 p-4">
          {uploading ? (
            <>
              <div className="h-6 w-6 rounded-full border-2 border-primary border-t-transparent animate-spin" />
              <span className="text-xs text-slate-500">Ap telechaje…</span>
            </>
          ) : (
            <>
              <div className="rounded-full bg-slate-50 p-3">
                <ImageIcon size={20} className="text-primary" />
              </div>
              <p className="text-xs text-slate-500 text-center">
                Klike oswa trennen yon imaj<br />
                <span className="text-slate-400">JPG, PNG, WebP</span>
              </p>
            </>
          )}
        </div>
      )}
    </div>
  );
}

function LibraryPicker({
  selected,
  onPick,
}: {
  selected: string | null;
  onPick: (src: string) => void;
}) {
  const [open, setOpen] = useState(false);

  return (
    <div className="mt-3">
      <button
        type="button"
        onClick={() => setOpen(v => !v)}
        aria-expanded={open}
        className="flex w-full items-center justify-between rounded-xl border border-slate-200 px-4 py-2.5 text-sm text-slate-600 transition hover:bg-slate-50"
      >
        <span className="flex items-center gap-2 font-medium">
          <ImageIcon size={14} className="text-primary" />
          Chwazi yon foto nan bibliyotèk la
        </span>
        <ChevronDown size={15} className={open ? 'rotate-180 transition-transform' : 'transition-transform'} />
      </button>

      {open && (
        <div className="mt-2 grid grid-cols-4 gap-2 rounded-xl bg-slate-50 p-3 sm:grid-cols-6">
          {PRODUCT_LIBRARY.map(item => {
            const isSelected = selected === item.src;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => { onPick(item.src); setOpen(false); }}
                aria-pressed={isSelected}
                title={item.label.ht}
                className={`overflow-hidden rounded-lg border-2 bg-white transition ${isSelected ? 'border-primary' : 'border-transparent hover:border-slate-300'}`}
              >
                <img src={item.src} alt={item.label.ht} loading="lazy" decoding="async" className="aspect-square w-full object-cover" />
                <span className="block truncate px-1 pb-1 text-note text-slate-600">{item.label.ht}</span>
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}

// â”€â”€ Product Modal â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

function ProductModal({
  product,
  userId,
  exchangeRate,
  onClose,
  onSaved,
}: {
  product: Product | null;
  userId: string;
  /** Taux saisi (1 USD = x HTG), ou `null` : aucune conversion USD → HTG. */
  exchangeRate: number | null;
  onClose: () => void;
  onSaved: () => void;
}) {
  const isEdit = !!product;
  const { canUse } = usePermissions();
  const libraryOn = canUse('product_library');
  const showProfitability = canUse('product_profitability');
  const canCalculateMargin = canUse('margin_calculator');

  const [form, setForm] = useState<ProductPayload>({
    name:           product?.name ?? '',
    category:       product?.category ?? '',
    purchase_price: product?.purchase_price ?? 0,
    sale_price:     product?.sale_price ?? 0,
    stock_quantity: product?.stock_quantity ?? 0,
    image_url:      product?.image_url ?? null,
    currency:              product?.currency              ?? 'HTG',
    delivery_cost:         product?.delivery_cost         ?? 0,
    packaging_cost:        product?.packaging_cost        ?? 0,
    other_cost:            product?.other_cost            ?? 0,
    commission_percent:    product?.commission_percent    ?? 0,
    target_margin_percent: product?.target_margin_percent ?? 30,
    reorder_point:         product?.reorder_point         ?? 5,
  });
  const [uploading, setUploading] = useState(false);
  const [saving,    setSaving]    = useState(false);
  const [error,     setError]     = useState('');
  // For new products, we need the ID before uploading
  const [tempId,    setTempId]    = useState<string | null>(product?.id ?? null);

  // Les frais annexes sont repliés par défaut : on ne veut pas alourdir la
  // saisie courante, mais ils doivent rester à un clic (Diagnostic 4).
  const hasExtraCosts =
    (form.delivery_cost ?? 0) > 0 ||
    (form.packaging_cost ?? 0) > 0 ||
    (form.other_cost ?? 0) > 0 ||
    (form.commission_percent ?? 0) > 0;
  const [showCosts, setShowCosts] = useState(hasExtraCosts);
  const [showSimulator, setShowSimulator] = useState(false);

  const libraryGuess = libraryOn && !form.image_url ? libraryMatch(form.name) : null;
  const previewUrl = form.image_url ?? libraryGuess?.src ?? null;

  const costCurrency = (form.currency ?? 'HTG') as CurrencyCode;

  // Prix d'achat en USD sans taux saisi : ni marge, ni prix conseillé, ni
  // aperçu converti — plutôt qu'un calcul au taux 1 ou 130.
  const rateMissing = needsRate(costCurrency) && exchangeRate === null;
  // Lu seulement si `!rateMissing` : taux saisi, ou coût déjà en HTG.
  const rate = exchangeRate ?? 1;

  // Coût complet + marge nette, recalculés à chaque frappe.
  const margin = rateMissing ? null : computeMargin({
    purchasePrice:     form.purchase_price,
    costCurrency,
    deliveryCost:      form.delivery_cost,
    packagingCost:     form.packaging_cost,
    otherCost:         form.other_cost,
    commissionPercent: form.commission_percent,
    salePrice:         form.sale_price,
    saleCurrency:      'HTG',
    exchangeRate:      rate,
    displayCurrency:   'HTG',
  });

  const advisedPrice = rateMissing ? 0 : suggestSalePrice(
    {
      purchasePrice:     form.purchase_price,
      costCurrency,
      deliveryCost:      form.delivery_cost,
      packagingCost:     form.packaging_cost,
      otherCost:         form.other_cost,
      commissionPercent: form.commission_percent,
    },
    {
      exchangeRate:        rate,
      displayCurrency:     'HTG',
      targetMarginPercent: form.target_margin_percent ?? 30,
    },
  );

  async function handleImageUpload(file: File) {
    setUploading(true);
    setError('');
    try {
      // For new products, create a temp ID for the path
      const idForPath = tempId ?? `temp-${Date.now()}`;
      const url = await uploadProductImage(userId, idForPath, file);
      setForm(f => ({ ...f, image_url: url }));
    } catch (e: any) {
      setError('Erè telechajman: ' + e.message);
    } finally {
      setUploading(false);
    }
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!form.name.trim()) { setError('Non pwodui obligatwa.'); return; }
    setSaving(true);
    setError('');
    try {
      if (isEdit) {
        unwrap(await updateProductAction(product.id, form));
      } else {
        const newId = unwrap(await createProductAction(form));
        // If image was uploaded with temp path, re-upload under real ID
        if (form.image_url && form.image_url.includes('temp-')) {
          setTempId(newId);
        }
      }
      onSaved();
      onClose();
    } catch (err: any) {
      // Le plafond du catalogue passe ici : « Votre catalogue est plein :
      // l'offre Esansyel couvre 50 fiches produits… ». C'est la phrase qui
      // décide d'un changement d'offre — elle ne peut pas être remplacée par
      // un message technique.
      setError(screenMessage(err, 'Le produit n’a pas pu être enregistré.'));
    } finally {
      setSaving(false);
    }
  }

  return (
    <motion.div
      className="fixed inset-0 z-50 flex items-center justify-center p-4 overflow-y-auto"
      initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}
    >
      <div className="absolute inset-0 bg-black/50 backdrop-blur-sm" onClick={onClose} />
      <motion.div
        className="relative w-full max-w-xl rounded-2xl bg-white shadow-2xl my-4"
        initial={{ scale: 0.95, y: 20 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.95, y: 20 }}
      >
        {/* Header */}
        <div className="flex items-center justify-between border-b border-slate-200 px-6 py-4">
          <div>
            <h2 className="text-lg font-semibold text-slate-800">
              {isEdit ? 'Modifye Pwodui' : 'Nouvo Pwodui'}
            </h2>
            <p className="text-sm text-slate-500 mt-0.5">
              {isEdit ? 'Mete ajou enfòmasyon ak foto pwodwi ou a' : 'Ajoute yon nouvo pwodwi ak foto li'}
            </p>
          </div>
          <button onClick={onClose} className="min-h-touch min-w-touch inline-flex items-center justify-center rounded-lg p-1.5 hover:bg-slate-100 transition-colors">
            <X size={18} className="text-slate-500" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="p-6">
          {error && (
            <div className="mb-4 rounded-xl bg-red-50 border border-red-200 px-4 py-3 text-sm text-red-600 flex items-center gap-2">
              <AlertTriangle size={14} />
              {error}
            </div>
          )}

          {/* Photo + fields layout */}
          <div className="flex gap-5">
            {/* Left: image */}
            <div className="w-36 shrink-0">
              <label className="block text-sm font-medium text-slate-700 mb-2">Foto Pwodui</label>
              <ImageUploadZone
                currentUrl={previewUrl}
                onUpload={handleImageUpload}
                uploading={uploading}
                fromLibrary={isLibraryImage(previewUrl)}
              />
            </div>

            {/* Right: fields */}
            <div className="flex-1 space-y-3">
              <div>
                <label className="block text-sm font-medium text-slate-700 mb-1.5">Non Pwodui *</label>
                <input
                  value={form.name}
                  onChange={e => setForm(f => ({ ...f, name: e.target.value }))}
                  placeholder="ex: Diri blanc 5kg"
                  className="w-full rounded-xl border border-slate-200 px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
                />
              </div>
              <div>
                <label className="block text-sm font-medium text-slate-700 mb-1.5">Kategori</label>
                <input
                  value={form.category ?? ''}
                  onChange={e => setForm(f => ({ ...f, category: e.target.value }))}
                  placeholder="ex: Alimantasyon"
                  className="w-full rounded-xl border border-slate-200 px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
                />
              </div>
              <div>
                <label className="block text-sm font-medium text-slate-700 mb-1.5">Kantite Stock</label>
                <input
                  type="number" min="0"
                  value={form.stock_quantity}
                  onChange={e => setForm(f => ({ ...f, stock_quantity: parseInt(e.target.value) || 0 }))}
                  className="w-full rounded-xl border border-slate-200 px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
                />
              </div>
            </div>
          </div>

          {libraryOn && (
            <LibraryPicker
              selected={previewUrl}
              onPick={src => setForm(f => ({ ...f, image_url: src }))}
            />
          )}

          {/* Prices row */}
          <div className="mt-4 grid grid-cols-2 gap-3">
            <div>
              <div className="mb-1.5 flex items-center justify-between">
                <label className="block text-sm font-medium text-slate-700">Pri Acha</label>
                {/* Acheter en USD et encaisser en HTG est le piège n°1 :
                    la devise d'achat doit être explicite. */}
                <div className="flex overflow-hidden rounded-lg border border-slate-200">
                  {(['HTG', 'USD'] as const).map(cur => (
                    <button
                      key={cur}
                      type="button"
                      onClick={() => setForm(f => ({ ...f, currency: cur }))}
                      className={
                        (form.currency ?? 'HTG') === cur
                          ? 'bg-primary px-2 py-0.5 text-note font-semibold text-white transition'
                          : 'bg-white px-2 py-0.5 text-note font-semibold text-slate-500 transition hover:bg-slate-50'
                      }
                    >
                      {cur}
                    </button>
                  ))}
                </div>
              </div>
              <input
                type="number" min="0" step="0.01"
                value={form.purchase_price}
                onChange={e => setForm(f => ({ ...f, purchase_price: parseFloat(e.target.value) || 0 }))}
                className="w-full rounded-xl border border-slate-200 px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
              />
              {/* Aperçu converti : seulement au taux saisi, jamais à 1 ou 130. */}
              {costCurrency === 'USD' && form.purchase_price > 0 && exchangeRate !== null && (
                <p className="mt-1 text-note text-slate-400">
                  ≈ {fmtHTG(form.purchase_price * exchangeRate)} HTG nan to jodi a ({exchangeRate})
                </p>
              )}
            </div>
            <div>
              <label className="block text-sm font-medium text-slate-700 mb-1.5">Pri Vant (HTG)</label>
              <input
                type="number" min="0" step="0.01"
                value={form.sale_price}
                onChange={e => setForm(f => ({ ...f, sale_price: parseFloat(e.target.value) || 0 }))}
                className="w-full rounded-xl border border-slate-200 px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
              />
            </div>
          </div>

          {/* Frais annexes — Diagnostic 4 : ce qui mange la marge sans se voir */}
          {showProfitability && <button
            type="button"
            onClick={() => setShowCosts(v => !v)}
            className="mt-3 flex w-full items-center justify-between rounded-xl border border-slate-200 px-4 py-2.5 text-sm text-slate-600 transition hover:bg-slate-50"
          >
            <span className="flex items-center gap-2 font-medium">
              <Calculator size={14} className="text-primary" />
              Frè anplis (livrezon, komisyon, anbalaj)
              {hasExtraCosts && !showCosts && (
                <span className="rounded-full bg-amber-100 px-2 py-0.5 text-note font-semibold text-amber-700">
                  aktif
                </span>
              )}
            </span>
            <ChevronDown size={15} className={showCosts ? 'rotate-180 transition-transform' : 'transition-transform'} />
          </button>}

          {showProfitability && showCosts && (
            <div className="mt-2 grid grid-cols-2 gap-3 rounded-xl bg-slate-50 p-4">
              {costFieldDefs(costCurrency).map(field => (
                <div key={field.key}>
                  <label className="mb-1 block text-xs font-medium text-slate-500">{field.label}</label>
                  <input
                    type="number" min="0" step={field.step}
                    value={form[field.key] ?? 0}
                    onChange={e => setForm(f => ({ ...f, [field.key]: parseFloat(e.target.value) || 0 }))}
                    className="w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 transition"
                  />
                </div>
              ))}
              <p className="col-span-2 text-note leading-relaxed text-slate-400">
                Sèy rekòmand : kantite ki deklanche yon alèt anvan ou fin an ripti.
              </p>
            </div>
          )}

          {/* Marge nette temps réel — le seul chiffre qui compte vraiment */}
          {/* Achat en USD sans taux saisi : marge non calculée, et on dit pourquoi. */}
          {showProfitability && form.sale_price > 0 && !margin && (
            <div className="mt-3 rounded-xl border border-slate-200 bg-slate-50 px-4 py-3">
              <div className="flex items-center justify-between text-sm font-medium text-slate-600">
                <span>Mòj nèt pa inite</span>
                <span className="font-bold">—</span>
              </div>
              <p className="mt-1 text-note text-slate-500">
                Pri acha a an {costCurrency} : mòj la pa ka kalkile san to chanj antrepriz la.{' '}
                <a href={RATE_LINK} className="font-semibold text-primary underline underline-offset-2">Mete to a</a>
              </p>
            </div>
          )}
          {showProfitability && form.sale_price > 0 && margin && (
            <div
              className={
                margin.isLoss
                  ? 'mt-3 rounded-xl border border-red-200 bg-red-50 px-4 py-3'
                  : 'mt-3 rounded-xl border border-emerald-100 bg-emerald-50/60 px-4 py-3'
              }
            >
              <div className="flex items-center justify-between">
                <div className={margin.isLoss
                  ? 'flex items-center gap-2 text-sm font-medium text-red-700'
                  : 'flex items-center gap-2 text-sm font-medium text-emerald-700'}
                >
                  {margin.isLoss ? <TrendingDown size={14} /> : <TrendingUp size={14} />}
                  {margin.isLoss ? 'Ou ap vann a pèt' : 'Mòj nèt pa inite'}
                </div>
                <span className={margin.isLoss ? 'font-bold text-red-700' : 'font-bold text-emerald-700'}>
                  {fmtHTG(margin.netMargin)} HTG · {margin.marginPercent.toFixed(1)}%
                </span>
              </div>
              <div className="mt-2 grid grid-cols-3 gap-2 border-t border-black/5 pt-2 text-note text-slate-500">
                <span>Kou konplè<br /><b className="text-slate-800">{fmtHTG(margin.landedCost)}</b></span>
                <span>Frè anplis<br /><b className="text-slate-800">{fmtHTG(margin.extraCosts + margin.commission)}</b></span>
                <span>Pri planche<br /><b className="text-slate-800">{fmtHTG(margin.breakEvenPrice)}</b></span>
              </div>
            </div>
          )}

          {/* Prix conseillé pour atteindre la marge cible */}
          {canCalculateMargin && advisedPrice > 0 && Math.abs(advisedPrice - form.sale_price) > 0.5 && (
            <button
              type="button"
              onClick={() => setForm(f => ({ ...f, sale_price: advisedPrice }))}
              className="mt-2 flex w-full items-center justify-between rounded-xl border border-dashed border-accent bg-white px-4 py-2.5 text-sm transition hover:bg-accent/5"
            >
              <span className="flex items-center gap-2 text-slate-600">
                <Sparkles size={14} className="text-accent" />
                Pri konseye pou {form.target_margin_percent ?? 30}% mòj
              </span>
              <span className="font-bold text-primary">{fmtHTG(advisedPrice)} HTG</span>
            </button>
          )}

          {/* Simulateur de prix — Bonus 2. Chargé à la demande : il interroge
              l'historique de ventes, inutile de le faire à chaque ouverture. */}
          {isEdit && product && (
            <div className="mt-3">
              {showSimulator ? (
                <PriceSimulator productId={product.id} />
              ) : (
                <button
                  type="button"
                  onClick={() => setShowSimulator(true)}
                  className="flex w-full items-center justify-between rounded-xl border border-slate-200 px-4 py-2.5 text-sm text-slate-600 transition hover:bg-slate-50"
                >
                  <span className="flex items-center gap-2 font-medium">
                    <BarChart2 size={14} className="text-primary" />
                    E si m ta ogmante pri a ?
                  </span>
                  <ChevronDown size={15} />
                </button>
              )}
            </div>
          )}

          {/* Actions */}
          <div className="flex gap-3 mt-5">
            <button
              type="button" onClick={onClose}
              className="flex-1 rounded-xl border border-slate-200 py-2.5 text-sm font-medium text-slate-600 hover:bg-slate-50 transition"
            >
              Anile
            </button>
            <button
              type="submit" disabled={saving || uploading}
              className="flex-1 rounded-xl bg-primary py-2.5 text-sm font-semibold text-white hover:bg-primary-h transition disabled:opacity-50 flex items-center justify-center gap-2"
            >
              {saving
                ? <><div className="h-4 w-4 rounded-full border-2 border-white border-t-transparent animate-spin" /> Ap sove…</>
                : <><CheckCircle size={15} /> {isEdit ? 'Mete Ajou' : 'Kreye Pwodui'}</>
              }
            </button>
          </div>
        </form>
      </motion.div>
    </motion.div>
  );
}

// â”€â”€ Delete Confirm â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

function DeleteConfirm({ name, onConfirm, onCancel }: { name: string; onConfirm: () => void; onCancel: () => void }) {
  return (
    <motion.div
      className="fixed inset-0 z-50 flex items-center justify-center p-4"
      initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}
    >
      <div className="absolute inset-0 bg-primary/50" onClick={onCancel} />
      <motion.div
        className="relative w-full max-w-sm rounded-surface bg-white p-6 text-center shadow-pop"
        initial={{ scale: 0.95 }} animate={{ scale: 1 }} exit={{ scale: 0.95 }}
      >
        <div className="mx-auto mb-4 flex h-12 w-12 items-center justify-center rounded-full bg-red-100">
          <Trash2 size={20} className="text-red-600" />
        </div>
        <h3 className="text-lg font-semibold text-slate-800">Efase pwodui?</h3>
        <p className="mt-1.5 text-sm text-slate-500">
          <span className="font-medium text-slate-800">"{name}"</span> pral efase pou toujou.
        </p>
        <div className="mt-5 flex gap-3">
          <button onClick={onCancel} className="flex-1 rounded-xl border border-slate-200 py-2.5 text-sm font-medium text-slate-600 hover:bg-slate-50 transition">
            Anile
          </button>
          <button onClick={onConfirm} className="flex-1 rounded-xl bg-red-600 py-2.5 text-sm font-semibold text-white hover:bg-red-700 transition">
            Wi, Efase
          </button>
        </div>
      </motion.div>
    </motion.div>
  );
}

// â”€â”€ Product Card (e-commerce style) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

function ProductCard({
  product,
  exchangeRate,
  libraryOn,
  showProfitability,
  onEdit,
  onDelete,
}: {
  product: Product;
  /** Taux saisi, ou `null` : marge non calculée pour un achat en USD. */
  exchangeRate: number | null;
  libraryOn: boolean;
  showProfitability: boolean;
  onEdit: () => void;
  onDelete: () => void;
}) {
  const margin  = calcMargin(product, exchangeRate);
  const badge   = stockBadge(product.stock_quantity, product.reorder_point);
  const imgUrl  = product.image_url || (libraryOn ? libraryMatch(product.name)?.src : null);

  return (
    <motion.div
      layout
      initial={{ opacity: 0, y: 16 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, scale: 0.95 }}
      className="group overflow-hidden rounded-surface bg-white shadow-card transition-shadow duration-press hover:shadow-pop dark:bg-dark-surface"
    >
      {/* Product image */}
      <div className="relative aspect-square bg-surface overflow-hidden">
        {imgUrl ? (
          <img
            src={imgUrl}
            alt={product.name}
            loading="lazy"
            decoding="async"
            className="h-full w-full object-cover transition-transform duration-200 group-hover:scale-[1.02]"
            onError={e => { (e.target as HTMLImageElement).style.display = 'none'; }}
          />
        ) : (
          <div className="flex flex-col items-center justify-center h-full gap-2 text-slate-300">
            <Package size={40} strokeWidth={1.5} />
            <span className="text-xs">Pas de photo</span>
          </div>
        )}

        {/* Stock badge */}
        <div className="absolute top-2.5 left-2.5">
          <span className={`inline-flex min-h-touch items-center rounded-pill px-3 text-note font-semibold ${badge.cls}`}>
            {badge.label}
          </span>
        </div>

        {/* Marge nette — une vente à perte doit se voir, pas se cacher */}
        {/* Achat en USD sans taux saisi : pas de pourcentage inventé. */}
        {showProfitability && product.sale_price > 0 && !margin && (
          <div className="absolute top-2.5 right-2.5">
            <span
              title="Mòj pa kalkile : to chanj la manke"
              className="inline-flex min-h-touch items-center gap-1 rounded-pill bg-primary px-3 text-note font-semibold text-white"
            >
              — %
            </span>
          </div>
        )}
        {showProfitability && product.sale_price > 0 && margin && (
          <div className="absolute top-2.5 right-2.5">
            <span className={margin.isLoss
              ? 'inline-flex min-h-touch items-center gap-1 rounded-pill bg-danger px-3 text-note font-semibold text-white'
              : 'inline-flex min-h-touch items-center gap-1 rounded-pill bg-primary px-3 text-note font-semibold text-white'}
            >
              {margin.isLoss ? <TrendingDown size={10} /> : <TrendingUp size={10} />}
              {margin.marginPercent.toFixed(0)}%
            </span>
          </div>
        )}

        {/* Hover actions overlay — masqué seulement là où le survol existe :
            au doigt, Modifier / Supprimer doivent rester visibles. */}
        <div className="absolute inset-0 bg-gradient-to-t from-black/60 via-transparent to-transparent [@media(hover:hover)]:opacity-0 group-hover:opacity-100 transition-opacity duration-200 flex items-end justify-end p-3 gap-2">
          <button
            onClick={e => { e.stopPropagation(); onEdit(); }}
            className="min-h-touch rounded-pill bg-white px-3 text-note font-semibold text-primary shadow-card hover:bg-surface"
          >
            <Edit2 size={12} className="inline mr-1" />
            Modifye
          </button>
          <button
            onClick={e => { e.stopPropagation(); onDelete(); }}
            className="min-h-touch rounded-pill bg-white px-3 text-note font-semibold text-danger shadow-card hover:bg-danger-sub"
          >
            <Trash2 size={12} className="inline mr-1" />
            Efase
          </button>
        </div>
      </div>

      {/* Product info */}
      <div className="p-4">
        {product.category && (
          <span className="inline-flex items-center gap-1 text-note font-semibold uppercase tracking-widest text-primary mb-1.5">
            <Tag size={9} />
            {product.category}
          </span>
        )}
        <h3 className="font-semibold text-slate-800 text-sm leading-snug line-clamp-2 mb-3">
          {product.name}
        </h3>

        {/* Prices */}
        <div className="flex items-end justify-between">
          <div>
            <p className="text-note text-muted mb-0.5">Pri Vant</p>
            <p className="amount text-card font-semibold text-primary">
              {fmtHTG(product.sale_price)} <span className="text-note font-normal text-muted">HTG</span>
            </p>
          </div>
          {showProfitability && <div className="text-right">
            <p className="text-note text-muted mb-0.5">Pri Acha</p>
            <p className="text-body text-text2">{fmtCur(product.purchase_price, product.currency)}</p>
          </div>}
        </div>

        {/* Bottom bar */}
        <div className="mt-3 flex items-center justify-between border-t border-border pt-3">
          {showProfitability && <span className="text-note text-muted">
            Valè: <span className="font-medium text-primary">{fmtCur(product.purchase_price * product.stock_quantity, product.currency)}</span>
          </span>}
          <button
            onClick={onEdit}
            className="min-h-touch min-w-touch inline-flex items-center justify-center rounded-pill bg-surface2 px-3 text-note font-semibold text-primary hover:bg-border"
          >
            <Upload size={10} className="inline mr-1" />
            Foto
          </button>
        </div>
      </div>
    </motion.div>
  );
}

// â”€â”€ Main Page â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

export function ProductsClient({
  initialProducts,
  initialUserId,
  exchangeRate: initialExchangeRate,
}: {
  initialProducts: Product[];
  initialUserId: string;
  /** Taux servi par la page serveur : évite d'attendre le contexte client. */
  exchangeRate?: number;
}) {
  const [products,     setProducts]     = useState<Product[]>(initialProducts);
  const [loading,      setLoading]      = useState(false);
  const [search,       setSearch]       = useState('');
  const [filterCat,    setFilterCat]    = useState('');
  const [lowStockOnly, setLowStockOnly] = useState(false);
  const [showModal,    setShowModal]    = useState(false);
  const [editProduct,  setEditProduct]  = useState<Product | null>(null);
  const [deleteTarget, setDeleteTarget] = useState<Product | null>(null);
  const [userId]                        = useState(initialUserId);
  const [error,        setError]        = useState('');
  const [showCalc,     setShowCalc]     = useState(false);

  const { company } = useCompany();
  const { canUse } = usePermissions();
  const libraryOn = canUse('product_library');
  const canCalc = canUse('margin_calculator');
  const showProfitability = canUse('product_profitability');
  // Taux SAISI de l'entreprise active, ou `null`. Le contexte client fait foi
  // dès qu'il est chargé ; avant, le taux servi par la page serveur (déjà
  // filtré sur `exchangeRateSet`). Jamais de repli à 1 ni à 130.
  const exchangeRate: number | null = company
    ? (company.exchangeRateSet ? company.exchangeRate : null)
    : (isExchangeRateSet(initialExchangeRate) ? Number(initialExchangeRate) : null);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      setProducts(unwrap(await getProductsAction()));
    } catch (e: any) {
      setError(screenMessage(e, 'Erè chajman.'));
    } finally {
      setLoading(false);
    }
  }, []);

  // Computed stats
  // Valeur du stock en HTG (l'étiquette « G » de la carte) : chaque prix
  // d'achat est converti depuis SA devise. Un achat en USD sans taux saisi rend
  // le total inconnu — « … », pas une somme de dollars et de gourdes.
  const stockValues = products.map(p => {
    const v = p.purchase_price * p.stock_quantity;
    return v === 0 ? 0 : toHtg(v, p.currency, exchangeRate);
  });
  const totalValue: number | null = stockValues.some(v => v === null)
    ? null
    : stockValues.reduce<number>((s, v) => s + (v ?? 0), 0);
  const margins     = products.map(p => calcMargin(p, exchangeRate));
  // Produits vendus dont la marge n'a pas pu être calculée (achat en USD, pas
  // de taux saisi) : la moyenne serait fausse, elle s'affiche « … ».
  const unconvertedMargins = products.filter((p, i) => p.sale_price > 0 && margins[i] === null).length;
  const avgMargin: number | null = !products.length
    ? 0
    : unconvertedMargins > 0
      ? null
      : margins.reduce((s, m) => s + (m?.marginPercent ?? 0), 0) / products.length;
  const outOfStock  = products.filter(p => p.stock_quantity === 0).length;
  // Vendre à perte sans le savoir est le problème n°1 du document : on le compte.
  // Parmi les marges calculables : les autres attendent le taux (voir la mention).
  const atLoss      = showProfitability ? products.filter(
    (p, i) => p.sale_price > 0 && margins[i]?.isLoss === true,
  ).length : 0;
  const usdProducts = products.filter(p => needsRate(p.currency)).length;
  const lowStock    = products.filter(
    p => p.stock_quantity > 0 && p.stock_quantity <= (p.reorder_point || 5),
  ).length;

  // Categories
  const categories  = [...new Set(products.map(p => p.category).filter(Boolean))] as string[];

  // Filtered
  const filtered = products.filter(p => {
    const q = search.toLowerCase();
    const matchSearch = !search || p.name.toLowerCase().includes(q) || (p.category ?? '').toLowerCase().includes(q);
    const matchCat    = !filterCat || p.category === filterCat;
    const matchStock = !lowStockOnly || (p.stock_quantity > 0 && p.stock_quantity <= (p.reorder_point || 5));
    return matchSearch && matchCat && matchStock;
  });

  const { t } = useLanguage();

  // L'export suit la recherche et la catégorie : le fichier contient les
  // produits affichés, pas le catalogue entier.
  function exportCsv() {
    const csv = toCsv(filtered, [
      { header: t({ fr: 'Produit', ht: 'Pwodui' }),                      value: p => p.name },
      { header: t({ fr: 'Catégorie', ht: 'Kategori' }),                  value: p => p.category ?? '' },
      { header: t({ fr: "Prix d'achat", ht: 'Pri acha' }),               value: p => p.purchase_price },
      { header: t({ fr: "Devise d'achat", ht: 'Deviz acha' }),           value: p => p.currency ?? 'HTG' },
      { header: t({ fr: 'Prix de vente (HTG)', ht: 'Pri vant (HTG)' }),  value: p => p.sale_price },
      { header: t({ fr: 'Stock', ht: 'Stock' }),                         value: p => p.stock_quantity },
      { header: t({ fr: 'Seuil de réapprovisionnement', ht: 'Sèy rekòmand' }), value: p => p.reorder_point ?? '' },
      ...(showProfitability ? [{
        header: t({ fr: 'Marge nette (%)', ht: 'Mòj nèt (%)' }),
        value: (p: Product) => {
          const m = p.sale_price > 0 ? calcMargin(p, exchangeRate) : null;
          return m ? Number(m.marginPercent.toFixed(1)) : '';
        },
      }] : []),
    ]);
    downloadCsv(csv, csvFilename('produits'));
  }

  function openAdd()            { setEditProduct(null); setShowModal(true); }
  function openEdit(p: Product) { setEditProduct(p);    setShowModal(true); }

  async function handleDelete() {
    if (!deleteTarget) return;
    try {
      unwrap(await deleteProductAction(deleteTarget.id));
      setDeleteTarget(null);
      load();
    } catch (e: any) { setError(screenMessage(e, 'Le produit n’a pas pu être supprimé.')); }
  }

  return (
    <div className="min-h-screen">
      <div className="mx-auto max-w-7xl px-4 py-6 md:px-6 space-y-6">

        {/* â”€â”€ Header â”€â”€ */}
        <div className="flex flex-col gap-4 rounded-surface bg-white p-5 shadow-card sm:flex-row sm:items-center sm:justify-between">
          <div>
            <p className="text-note font-semibold uppercase tracking-wide text-muted">{t({ fr: 'Catalogue', ht: 'Katalòg' })}</p>
            <h1 className="mt-1 text-screen font-semibold text-primary">{t({ fr: 'Produits', ht: 'Pwodwi' })}</h1>
            <p className="mt-1 text-body text-text2">{t({ fr: 'Gérez vos produits, vos prix et vos stocks.', ht: 'Jere pwodwi, pri ak nivo stock ou.' })}</p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <button
              onClick={exportCsv}
              disabled={loading || filtered.length === 0}
              className="pressable inline-flex min-h-action items-center gap-2 rounded-pill border border-border px-4 text-body font-semibold text-primary hover:bg-surface disabled:opacity-50"
            >
              {t({ fr: 'Exporter (CSV)', ht: 'Ekspòte (CSV)' })}
            </button>
            {canCalc && <button
              onClick={() => setShowCalc(v => !v)}
              className="pressable inline-flex min-h-action items-center gap-2 rounded-pill border border-border px-4 text-body font-semibold text-primary hover:bg-surface"
            >
              <Calculator size={16} />
              Kalkilatè mòj
            </button>}
            <button
              onClick={openAdd}
              className="pressable inline-flex min-h-action items-center gap-2 rounded-pill bg-accent px-5 text-body font-semibold text-accent-ink shadow-card hover:bg-accent-h"
            >
              <Plus size={16} />
              Nouvo Pwodui
            </button>
          </div>
        </div>

        {/* Calculateur de marge autonome — pour tester un prix avant même de
            créer la fiche produit (Diagnostic 1). */}
        {canCalc && showCalc && (
          <MarginCalculator
            exchangeRate={exchangeRate}
            displayCurrency="HTG"
          />
        )}

        {/* Alertes qui coûtent de l'argent : vendre à perte, tomber en rupture */}
        {(atLoss > 0 || lowStock > 0) && (
          <div className="flex flex-col gap-2 sm:flex-row">
            {atLoss > 0 && (
              <div className="flex flex-1 items-center gap-3 rounded-2xl border border-red-200 bg-red-50 px-4 py-3">
                <TrendingDown size={18} className="shrink-0 text-red-600" />
                <p className="text-sm text-red-800">
                  <b>{atLoss} pwodwi</b> ap vann a pèt apre tout frè yo. Louvri fich la pou wè pri planche a.
                </p>
              </div>
            )}
            {lowStock > 0 && (
              <div className="flex flex-1 items-center gap-3 rounded-2xl border border-amber-200 bg-amber-50 px-4 py-3">
                <AlertTriangle size={18} className="shrink-0 text-amber-600" />
                <p className="text-sm text-amber-800">
                  <b>{lowStock} pwodwi</b> rive nan sèy rekòmand la. Reyaprovizyone anvan ou pèdi vant.
                </p>
              </div>
            )}
          </div>
        )}

        {/* â”€â”€ KPI Strip â”€â”€ */}
        <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
          {[
            { label: t({ fr: 'Produits', ht: 'Pwodwi' }), value: String(products.length), icon: Package },
            { label: t({ fr: 'Valeur du stock', ht: 'Valè stock' }), value: totalValue === null ? '…' : `${fmtHTG(totalValue)} HTG`, icon: BarChart2 },
            { label: t({ fr: 'Stock bas', ht: 'Stock ba' }), value: String(lowStock), icon: AlertTriangle },
            ...(showProfitability ? [{ label: t({ fr: 'Marge moyenne', ht: 'Mòj mwayèn' }), value: avgMargin === null ? '…' : `${avgMargin.toFixed(1)} %`, icon: TrendingUp }] : []),
          ].map(k => (
            <div key={k.label} className="flex min-h-28 flex-col justify-between gap-3 rounded-surface bg-white p-4 shadow-card sm:p-5">
              <div className="flex items-center justify-between gap-2">
                <p className="text-note font-semibold uppercase tracking-wide text-muted">{k.label}</p>
                <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-pill bg-accent-sub text-primary">
                  <k.icon size={16} strokeWidth={1.8} />
                </span>
              </div>
              <p className="amount truncate text-card font-semibold text-primary">{k.value}</p>
            </div>
          ))}
        </div>

        {/* « … » et « — » s'expliquent : achats en USD, taux de change non saisi. */}
        {exchangeRate === null && usdProducts > 0 && (
          <p className="-mt-3 text-xs text-slate-500">
            {usdProducts} pwodwi achte an USD : valè stock la{showProfitability ? ' ak mòj yo' : ''} pa kalkile, to chanj antrepriz la pa ranpli.{' '}
            <a href={RATE_LINK} className="font-semibold text-primary underline underline-offset-2">Mete to a</a>
          </p>
        )}

        {error && (
          <div className="rounded-xl bg-red-50 border border-red-200 px-4 py-3 text-sm text-red-600 flex items-center gap-2">
            <AlertTriangle size={14} />
            {error}
          </div>
        )}

        {/* â”€â”€ Toolbar â”€â”€ */}
        <div className="flex flex-col gap-3 rounded-surface bg-white p-3 shadow-card sm:flex-row sm:flex-wrap sm:items-center">
          <div className="relative flex-1 max-w-sm">
            <Search size={15} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-slate-400" />
            <input
              value={search}
              onChange={e => setSearch(e.target.value)}
              placeholder={t({ fr: 'Nom, SKU ou code-barres', ht: 'Non, SKU oswa kòd-bar' })}
              aria-label={t({ fr: 'Rechercher un produit', ht: 'Chèche yon pwodwi' })}
              className="min-h-touch w-full rounded-pill border border-border bg-surface pl-10 pr-4 text-body text-primary outline-none placeholder:text-muted focus:border-accent"
            />
          </div>

          <div className="scrollbar-none flex gap-2 overflow-x-auto">
              <button
                onClick={() => setFilterCat('')}
                aria-pressed={!filterCat}
                className={`min-h-touch flex-shrink-0 rounded-pill px-4 text-note font-semibold ${!filterCat ? 'bg-primary text-white' : 'bg-surface2 text-text2 hover:bg-border'}`}
              >
                {t({ fr: 'Tout', ht: 'Tout' })} · {products.length}
              </button>
              {categories.map(cat => (
                <button
                  key={cat}
                  onClick={() => setFilterCat(cat === filterCat ? '' : cat)}
                  aria-pressed={filterCat === cat}
                  className={`min-h-touch flex-shrink-0 rounded-pill px-4 text-note font-semibold ${filterCat === cat ? 'bg-primary text-white' : 'bg-surface2 text-text2 hover:bg-border'}`}
                >
                  {cat} · {products.filter((product) => product.category === cat).length}
                </button>
              ))}
          </div>

          <button
            type="button"
            aria-pressed={lowStockOnly}
            onClick={() => setLowStockOnly((enabled) => !enabled)}
            className={`min-h-touch flex-shrink-0 rounded-pill px-4 text-note font-semibold ${lowStockOnly ? 'bg-primary text-white' : 'bg-surface2 text-text2 hover:bg-border'}`}
          >
            {t({ fr: 'Stock bas seulement', ht: 'Stock ba sèlman' })} · {lowStock}
          </button>

          <p className="text-note text-muted sm:ml-auto">
            {filtered.length} {t({ fr: 'produits', ht: 'pwodwi' })}
          </p>
        </div>

        {/* â”€â”€ Product Grid â”€â”€ */}
        {loading ? (
          <div className="grid grid-cols-2 gap-4 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5">
            {Array.from({ length: 10 }).map((_, i) => <SkeletonCard key={i} />)}
          </div>
        ) : filtered.length === 0 ? (
          <motion.div
            initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }}
            className="flex flex-col items-center justify-center py-24 text-center"
          >
            <div className="mb-4 rounded-full bg-slate-100 p-5">
              <Package size={36} className="text-primary" />
            </div>
            <h3 className="text-card font-semibold text-primary">
              {products.length === 0 && !search && !filterCat && !lowStockOnly
                ? t({ fr: 'Votre catalogue est vide', ht: 'Katalòg ou a vid' })
                : t({ fr: 'Aucun produit trouvé', ht: 'Pa jwenn pwodwi' })}
            </h3>
            <p className="mt-1.5 max-w-xs text-body text-text2">
              {products.length === 0 && !search && !filterCat && !lowStockOnly
                ? t({ fr: 'Ajoutez vos produits pour commencer à suivre les stocks et les ventes.', ht: 'Ajoute pwodwi pou kòmanse suiv stock ak lavant.' })
                : t({ fr: 'Modifiez votre recherche ou vos filtres.', ht: 'Chanje rechèch oswa filtè yo.' })}
            </p>
            {products.length === 0 && !search && !filterCat && !lowStockOnly && (
              <button
                onClick={openAdd}
                className="pressable mt-5 inline-flex min-h-action items-center gap-2 rounded-pill bg-accent px-5 text-body font-semibold text-accent-ink shadow-card hover:bg-accent-h"
              >
                <Plus size={15} />
                {t({ fr: 'Ajouter un produit', ht: 'Ajoute yon pwodwi' })}
              </button>
            )}
          </motion.div>
        ) : (
          <motion.div layout className="grid grid-cols-2 gap-4 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5">
            <AnimatePresence>
              {filtered.map(p => (
                <ProductCard
                  key={p.id}
                  product={p}
                  exchangeRate={exchangeRate}
                  libraryOn={libraryOn}
                  showProfitability={showProfitability}
                  onEdit={() => openEdit(p)}
                  onDelete={() => setDeleteTarget(p)}
                />
              ))}
            </AnimatePresence>
          </motion.div>
        )}
      </div>

      {/* â”€â”€ Modals â”€â”€ */}
      <AnimatePresence>
        {showModal && (
          <ProductModal
            product={editProduct}
            userId={userId}
            exchangeRate={exchangeRate}
            onClose={() => setShowModal(false)}
            onSaved={load}
          />
        )}
        {deleteTarget && (
          <DeleteConfirm
            name={deleteTarget.name}
            onConfirm={handleDelete}
            onCancel={() => setDeleteTarget(null)}
          />
        )}
      </AnimatePresence>
    </div>
  );
}

// Default export removed â€” use ProductsClient named export instead

