'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { supabase } from '../../../lib/supabaseClient';
import { formatCurrency } from '../../../lib/utils';
import { useLanguage } from '../../../components/LanguageWrapper';
import { Button } from '../../../components/Button';

type CreditPurchase = {
  id: string;
  supplier_name: string;
  product_name: string;
  quantity: number;
  total_purchase_amount: number;
  purchase_date: string;
};

export default function CreditPurchasesPage() {
  const { t } = useLanguage();
  const [credits, setCredits] = useState<CreditPurchase[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    async function loadCredits() {
      // Trois erreurs se cumulaient ici et vidaient la page en toutes
      // circonstances :
      //
      //   • `product_id` et `quantity` ne sont pas sur `purchases` — un achat
      //     porte plusieurs lignes, qui vivent dans `purchase_items` ;
      //   • le montant s'appelle `total_amount`, pas `total_purchase_amount` ;
      //   • `payment_status` vaut `'credit'` en base, « À Crédit » n'étant que
      //     le libellé affiché (app/actions/purchases.ts:51).
      //
      // La première suffisait déjà à faire échouer la requête entière.
      const [purchasesResponse, suppliersResponse] = await Promise.all([
        supabase
          .from('purchases')
          .select('id,supplier_id,total_amount,purchase_date,purchase_items(product_name,quantity)')
          .eq('payment_status', 'credit')
          .is('deleted_at', null)
          .order('purchase_date', { ascending: false }),
        supabase.from('suppliers').select('id,name'),
      ]);

      const purchaseData = purchasesResponse.data ?? [];
      const suppliersData = suppliersResponse.data ?? [];

      const supplierMap = new Map(suppliersData.map((supplier: any) => [supplier.id, supplier.name]));

      if (purchasesResponse.error) {
        console.error('[CreditPurchasesPage] erreur', purchasesResponse.error.message);
        setCredits([]);
      } else {
        setCredits(
          purchaseData.map((item: any) => {
            const lines = item.purchase_items ?? [];
            return {
              id: item.id,
              supplier_name: supplierMap.get(item.supplier_id) ?? '—',
              // Un achat peut couvrir plusieurs produits : on nomme le premier
              // et on signale les autres plutôt que de n'en montrer qu'un seul
              // en laissant croire que c'est tout.
              product_name: lines.length === 0
                ? '—'
                : lines.length === 1
                  ? (lines[0].product_name ?? '—')
                  : `${lines[0].product_name ?? '—'} +${lines.length - 1}`,
              quantity: lines.reduce((sum: number, l: any) => sum + Number(l.quantity ?? 0), 0),
              total_purchase_amount: Number(item.total_amount),
              purchase_date: item.purchase_date,
            };
          })
        );
      }

      setLoading(false);
    }

    loadCredits();
  }, []);

  return (
    <div className="space-y-6">
      <div className="rounded-surface border border-border bg-white p-5 shadow-card dark:border-dark-border dark:bg-dark-surface md:p-6">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <p className="text-note font-semibold uppercase tracking-widest text-muted">{t({ fr: 'Achats à crédit', ht: 'Acha a kredi' })}</p>
            <h1 className="text-2xl font-bold text-primary dark:text-dark-text md:text-3xl">{t({ fr: 'Transactions en attente', ht: 'Tranzaksyon annatant' })}</h1>
            <p className="mt-2 max-w-2xl text-body text-muted dark:text-dark-muted">{t({ fr: 'Les achats marqués « À crédit » sont visibles ici sans impacter immédiatement la trésorerie.', ht: 'Acha ki make « Sou kredi » parèt isit la san yo pa afekte lajan kach tousuit.' })}</p>
          </div>
          {/* Cette liste ne sait pas solder une dette : le bouton « Payer » vit
              sur /dettes, on y renvoie plutôt que de laisser une impasse. */}
          <div className="flex flex-wrap items-center gap-2">
            <Link href="/dettes" className="pressable inline-flex min-h-touch items-center rounded-pill bg-accent px-5 text-note font-semibold text-primary shadow-pop">
              {t({ fr: 'Payer une dette fournisseur', ht: 'Peye yon dèt founisè' })}
            </Link>
            <Button type="button" onClick={() => window.history.back()}>
              {t({ fr: 'Retour', ht: 'Retounen' })}
            </Button>
          </div>
        </div>
      </div>

      <div className="rounded-surface border border-border bg-white p-4 shadow-card dark:border-dark-border dark:bg-dark-surface md:p-5">
        {loading ? (
          <p className="py-10 text-center text-body text-muted dark:text-dark-muted">{t({ fr: 'Chargement des achats à crédit…', ht: 'Chajman acha a kredi…' })}</p>
        ) : credits.length === 0 ? (
          <p className="py-10 text-center text-body text-muted dark:text-dark-muted">{t({ fr: 'Aucun achat à crédit trouvé.', ht: 'Pa gen acha a kredi jwenn.' })}</p>
        ) : (
          <>
            <div className="space-y-3 md:hidden">
              {credits.map((credit) => (
                <article key={credit.id} className="rounded-control border border-border bg-white p-4 dark:border-dark-border dark:bg-dark-surface">
                  <div className="flex items-start justify-between gap-3">
                    <div className="min-w-0">
                      <h2 className="truncate text-body font-semibold text-primary dark:text-dark-text">{credit.supplier_name}</h2>
                      <p className="mt-1 truncate text-note text-muted dark:text-dark-muted">{credit.product_name}</p>
                    </div>
                    <p className="amount shrink-0 text-body font-bold text-warning">{formatCurrency(credit.total_purchase_amount)}</p>
                  </div>
                  <dl className="mt-4 grid grid-cols-2 gap-3 border-t border-border pt-3 dark:border-dark-border">
                    <div>
                      <dt className="text-note text-muted dark:text-dark-muted">{t({ fr: 'Quantité', ht: 'Kantite' })}</dt>
                      <dd className="mt-1 text-body font-medium text-primary dark:text-dark-text">{credit.quantity}</dd>
                    </div>
                    <div>
                      <dt className="text-note text-muted dark:text-dark-muted">{t({ fr: 'Date', ht: 'Dat' })}</dt>
                      <dd className="mt-1 text-body font-medium text-primary dark:text-dark-text">
                        {new Date(credit.purchase_date).toLocaleDateString('fr-FR')}
                      </dd>
                    </div>
                  </dl>
                </article>
              ))}
            </div>
            <div className="hidden overflow-x-auto md:block">
              <table className="min-w-full border-collapse text-left text-sm text-text dark:text-dark-text">
                <thead>
                  <tr className="border-b border-border dark:border-dark-border">
                    <th className="px-4 py-3 text-note font-semibold text-muted">{t({ fr: 'Fournisseur', ht: 'Founisè' })}</th>
                    <th className="px-4 py-3 text-note font-semibold text-muted">{t({ fr: 'Produit', ht: 'Pwodui' })}</th>
                    <th className="px-4 py-3 text-note font-semibold text-muted">{t({ fr: 'Quantité', ht: 'Kantite' })}</th>
                    <th className="px-4 py-3 text-note font-semibold text-muted">{t({ fr: 'Montant', ht: 'Montan' })}</th>
                    <th className="px-4 py-3 text-note font-semibold text-muted">{t({ fr: 'Date', ht: 'Dat' })}</th>
                  </tr>
                </thead>
                <tbody>
                  {credits.map((credit) => (
                    <tr key={credit.id} className="border-b border-border transition-colors last:border-0 hover:bg-surface dark:border-dark-border dark:hover:bg-white/5">
                      <td className="px-4 py-4 font-medium">{credit.supplier_name}</td>
                      <td className="px-4 py-4 text-text2 dark:text-dark-text2">{credit.product_name}</td>
                      <td className="px-4 py-4 text-text2 dark:text-dark-text2">{credit.quantity}</td>
                      <td className="amount px-4 py-4 font-semibold text-warning">{formatCurrency(credit.total_purchase_amount)}</td>
                      <td className="px-4 py-4 text-muted dark:text-dark-muted">{new Date(credit.purchase_date).toLocaleDateString('fr-FR')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </>
        )}
      </div>
    </div>
  );
}
