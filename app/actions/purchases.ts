'use server';

import { getBusinessContext } from '../../lib/serverAuth';
import { revalidatePath } from 'next/cache';
import { recordPurchaseEntry } from '../../lib/accounting/posting';
import { logActivity } from '../../lib/activityLog';
import { notify } from '../../lib/notify';

// ── Types ─────────────────────────────────────────────────────────────────────

export type SavePurchasePayload = {
  supplier_id:             string;
  product_id:              string;
  product_name:            string;
  quantity:                number;
  purchase_price_per_unit: number;
  total_purchase_amount:   number;
  discount_percent?:       number;
  payment_status:          'Payé' | 'À Crédit';   // UI values — mapped to DB below
  payment_method?:         string;
  currency?:               'HTG' | 'USD';
  metadata?:               Record<string, string>;
  /** Optionnel : à défaut, l'entrepôt le plus ancien du commerce est utilisé. */
  warehouse_id?:           string;
};

async function rollbackPurchase(supabase: any, purchaseId: string) {
  await supabase.from('supplier_transactions').delete().eq('reference_type', 'purchase').eq('reference_id', purchaseId);
  await supabase.from('inventory_movements').delete().eq('reference_type', 'purchase').eq('reference_id', purchaseId);
  await supabase.from('purchase_items').delete().eq('purchase_id', purchaseId);
  await supabase.from('purchases').delete().eq('id', purchaseId);
}

// ── savePurchase ──────────────────────────────────────────────────────────────

/** Non exporté : un fichier 'use server' n'exporte que des fonctions async. */
const EXCHANGE_RATE_MISSING_MESSAGE =
  "Renseignez le taux USD/HTG de l'entreprise (Paramètres) avant d'enregistrer un montant en dollars.";

/**
 * `{ error }` pour un refus que le formulaire doit afficher tel quel : en
 * production, Next masque le message d'une exception levée par une action.
 */
export async function savePurchase(payload: SavePurchasePayload): Promise<true | { error: string }> {
  // Ces quatre refus étaient LEVÉS, dans la fonction même dont le commentaire
  // ci-dessus explique pourquoi elle renvoie ses refus. Le formulaire affichait
  // donc la phrase anglaise de Next à la place de « Founisè obligatwa. » —
  // c'est-à-dire à la place de la seule chose qui disait quoi corriger.
  if (!payload.supplier_id)  return { error: 'Founisè obligatwa.' };
  if (!payload.product_id)   return { error: 'Pwodui obligatwa.' };
  if (payload.quantity <= 0) return { error: 'Kantite pa valab.' };
  if (payload.purchase_price_per_unit < 0) return { error: 'Pri inite pa valab.' };

  const { supabase, businessId, userId, exchangeRate, exchangeRateSet } = await getBusinessContext();

  const discountPct   = payload.discount_percent ?? 0;
  const currency      = payload.currency ?? 'HTG';

  // Un achat en dollars ne s'enregistre qu'avec le taux saisi par le marchand :
  // sinon purchases.exchange_rate et le journal porteraient 1 (défaut de
  // colonne, ou NULL) — il n'y a plus de repli à 130. Refus avant toute écriture.
  if (currency === 'USD' && !exchangeRateSet) {
    return { error: EXCHANGE_RATE_MISSING_MESSAGE };
  }

  const subtotal      = parseFloat((payload.quantity * payload.purchase_price_per_unit).toFixed(2));
  const discountAmt   = parseFloat((subtotal * discountPct / 100).toFixed(2));
  const total         = parseFloat(payload.total_purchase_amount.toFixed(2));

  // Map UI → DB enums
  const dbStatus = payload.payment_status === 'Payé' ? 'paid' : 'credit';
  const paidAmt  = dbStatus === 'paid' ? total : 0;

  const METHOD_MAP: Record<string, string> = {
    'Espèces': 'Cash', 'Cash': 'Cash',
    'Moncash': 'MonCash', 'MonCash': 'MonCash',
    'Natcash': 'Natcash',
    'Carte Visa': 'Card', 'Card': 'Card',
    'Virement': 'Virement', 'Chèque': 'Chèque', 'Crédit': 'Crédit',
  };
  const dbMethod = payload.payment_method
    ? (METHOD_MAP[payload.payment_method] ?? 'Cash')
    : null;

  // Generate PO number app-side (avoids permission issue on global_doc_seq)
  const year  = new Date().getFullYear();
  const rand  = Math.floor(Math.random() * 900000) + 100000;
  const poNumber = `PO-${year}-${rand}`;

  // ── 1. Insert purchase header ──────────────────────────────────────────────
  const { data: purchaseRow, error: pErr } = await supabase
    .from('purchases')
    .insert({
      business_id:     businessId,
      supplier_id:     payload.supplier_id,
      po_number:       poNumber,
      purchase_date:   new Date().toISOString().split('T')[0],
      status:          'confirmed',
      currency,
      exchange_rate:    currency === 'USD' ? exchangeRate : 1,
      subtotal_amount: subtotal,
      discount_amount: discountAmt,
      total_amount:    total,
      paid_amount:     paidAmt,
      payment_method:  dbMethod,
      payment_status:  dbStatus,
      metadata:        payload.metadata ?? null,
      created_by:      userId,
    })
    .select('id')
    .single();

  if (pErr) throw new Error(pErr.message);
  const purchaseId = purchaseRow.id;
  // Le journal d'activité et la notification « Nouvel achat » partent en fin
  // de parcours, une fois l'achat entièrement écrit : émis ici, ils survivaient
  // à chacune des annulations ci-dessous et annonçaient un achat disparu.

  // ── 2. Insert purchase_item ────────────────────────────────────────────────
  const { error: iErr } = await supabase
    .from('purchase_items')
    .insert({
      purchase_id:      purchaseId,
      business_id:      businessId,
      product_id:       payload.product_id,
      product_name:     payload.product_name,
      quantity:         payload.quantity,
      unit_cost:        payload.purchase_price_per_unit,
      discount_percent: discountPct,
      discount_amount:  discountAmt,
      line_total:       total,
      quantity_received: payload.quantity,
      currency,
    });

  // Une ligne refusée laissait l'en-tête en place : un achat sans article,
  // compté comme dette fournisseur dans /dettes. On défait ce qui a déjà été
  // écrit pour cet achat avant de rendre l'erreur, comme les étapes suivantes.
  if (iErr) {
    await rollbackPurchase(supabase, purchaseId);
    throw new Error(iErr.message);
  }

  // ── 3. Réception de marchandise via le noyau transactionnel ─────────────
  // Le noyau gère atomiquement : vérification du produit, mise à jour de
  // warehouse_stock (via trigger), insertion dans inventory_movements et
  // mise à jour de products.stock_quantity. La clé d'idempotence empêche
  // toute double réception en cas de rejeu.
  let warehouseId = payload.warehouse_id ?? null;
  if (!warehouseId) {
    const { data: warehouses, error: whErr } = await supabase
      .from('warehouses')
      .select('id')
      .eq('business_id', businessId)
      .order('created_at', { ascending: true })
      .limit(1);

    if (whErr) {
      await rollbackPurchase(supabase, purchaseId);
      return { error: 'Impossible de récupérer l’entrepôt par défaut.' };
    }

    warehouseId = warehouses?.[0]?.id ?? null;

    if (!warehouseId) {
      const { data: created, error: createWhErr } = await supabase
        .from('warehouses')
        .insert({ business_id: businessId, name: 'Dépôt principal', is_default: true })
        .select('id')
        .single();

      if (createWhErr || !created) {
        await rollbackPurchase(supabase, purchaseId);
        console.error('[savePurchase] entrepôt par défaut :', createWhErr);
        return { error: 'Impossible de créer l’entrepôt par défaut.' };
      }
      warehouseId = created.id;
    }
  }

  // Clé d'idempotence déterministe par réception d'achat.
  const clientRef = `purchase-${purchaseId}-${payload.product_id}`;

  const { data: stockResult, error: stockErr } = await supabase
    .rpc('fn_stock_operation', {
      p_operation_key: clientRef,
      p_operation_type: 'purchase_in',
      p_business_id: businessId,
      p_warehouse_id: warehouseId,
      p_product_id: payload.product_id,
      p_variant_id: null,
      p_quantity: payload.quantity,
      p_unit_cost: payload.purchase_price_per_unit,
      p_currency: currency,
      p_reference_type: 'purchase',
      p_reference_id: purchaseId,
      p_notes: `Acha — ${poNumber}`,
      p_created_by: userId,
    });

  if (stockErr) {
    await rollbackPurchase(supabase, purchaseId);
    throw new Error(stockErr.message);
  }
  const stockRow = (stockResult as any[])?.[0];
  if (!stockRow || !stockRow.ok) {
    await rollbackPurchase(supabase, purchaseId);
    throw new Error(stockRow?.error_message || 'Échec de la réception de stock.');
  }

  // ── 5. Record supplier transaction ───────────────────────────────────────
  const { error: txErr } = await supabase.from('supplier_transactions').insert({
    business_id:      businessId,
    supplier_id:      payload.supplier_id,
    transaction_date: new Date().toISOString(),
    type:             dbStatus === 'credit' ? 'credit' : 'purchase',
    amount:           total,
    currency,
    description:      `Acha ${payload.product_name} ×${payload.quantity} — ${poNumber}`,
    reference_type:   'purchase',
    reference_id:     purchaseId,
    created_by:       userId,
  });

  if (txErr) {
    // Libérer la clé d'idempotence pour permettre un rejet ultérieur.
    // Le noyau a déjà mis à jour le stock : cette écriture partielle est
    // une limite connue de ce chemin d'erreur rare (transaction fournisseur
    // refusée après mise à jour du stock réussie).
    await supabase
      .from('stock_operations')
      .delete()
      .eq('operation_key', `purchase-${purchaseId}-${payload.product_id}`);
    await rollbackPurchase(supabase, purchaseId);
    throw new Error(txErr.message);
  }

  // L'achat est complet — en-tête, ligne, stock, mouvement, transaction
  // fournisseur : c'est maintenant, et seulement maintenant, qu'on l'annonce.
  void logActivity({ action: 'create', entity: 'purchase', entityId: purchaseId, newValues: { product_name: payload.product_name, total: total, status: dbStatus } });
  void notify({
    companyId: businessId, triggeredBy: userId,
    type: 'purchase_created',
    title: `Nouvel achat — ${payload.product_name}`,
    body: `Qté : ${payload.quantity} · Montant : ${total.toLocaleString('fr-FR')} ${currency}`,
    entity: 'purchase', entityId: purchaseId,
    data: { product: payload.product_name, quantity: payload.quantity, total, currency },
  });

  try {
    await recordPurchaseEntry({
      purchaseId,
      poNumber,
      amount: total,
      isCredit: dbStatus === 'credit',
      date: new Date().toISOString().split('T')[0],
      currency,
      paymentMethod: dbMethod ?? 'Cash',
      exchangeRate: currency === 'USD' ? exchangeRate : 1,
    });
  } catch (error) {
    console.error('[accounting] recordPurchaseEntry failed:', (error as Error).message);
  }

  revalidatePath('/purchases');
  revalidatePath('/products');
  revalidatePath('/dettes');
  revalidatePath('/rapports/comptabilite');

  return true;
}
