'use client';

import Link from 'next/link';
import { NewPurchaseForm } from '../../components/NewPurchaseForm';
import { useLanguage } from '../../components/LanguageWrapper';

export default function PurchasesPage() {
  const { t } = useLanguage();

  return (
    <div className="space-y-6">
      <div className="rounded-surface border border-border bg-white p-5 shadow-card dark:border-dark-border dark:bg-dark-surface md:p-6">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <p className="text-note font-semibold uppercase tracking-widest text-muted">{t({ fr: 'Achats', ht: 'Acha' })}</p>
            <h1 className="text-2xl font-bold text-primary dark:text-dark-text md:text-3xl">{t({ fr: 'Créer un nouvel achat', ht: 'Kreye yon nouvo acha' })}</h1>
          </div>
          <div className="flex flex-col gap-3 sm:items-end">
            <div className="rounded-control bg-surface px-4 py-3 text-note text-text2 dark:bg-dark-bg dark:text-dark-text2">
              {t({ fr: 'Les achats à crédit sont visibles dans une vue dédiée sans impacter immédiatement le cash-flow.', ht: 'Acha ak kredi parèt nan yon vi espesyal san yo pa afekte lajan kach imedyatman.' })}
            </div>
            <Link href="/purchases/credits" className="pressable inline-flex min-h-touch items-center rounded-pill bg-accent px-5 text-note font-semibold text-primary shadow-pop">
              {t({ fr: 'Voir les achats à crédit', ht: 'Wè acha ak kredi' })}
            </Link>
          </div>
        </div>
      </div>

      <NewPurchaseForm />
    </div>
  );
}
