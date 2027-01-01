import Link from 'next/link';
import { ArrowLeft } from 'lucide-react';
import { getMovementCenter, getWarehouseOptions } from '../../actions/movements';
import { MovementsClient } from './MovementsClient';

export const metadata = {
  title: 'Historique des mouvements · ProfitPilot',
};

export const dynamic = 'force-dynamic';

export default async function MovementsPage() {
  const [initialData, warehouses] = await Promise.all([
    getMovementCenter({ page: 1, pageSize: 10 }).catch(() => null),
    getWarehouseOptions().catch(() => []),
  ]);

  return (
    <div className="min-h-screen bg-[var(--color-bg)]">
      <div className="border-b border-slate-200 bg-white">
        <div className="max-w-7xl mx-auto px-4 sm:px-6 py-4">
          <Link
            href="/inventory"
            className="inline-flex items-center gap-1.5 text-xs font-medium text-slate-500 hover:text-slate-800 transition mb-3"
          >
            <ArrowLeft size={14} />
            Retour à l’inventaire
          </Link>
          <h1 className="text-2xl font-semibold text-slate-800">Historique des mouvements</h1>
          <p className="mt-1 text-sm text-slate-500">
            Suivez toutes les entrées, sorties et corrections de votre stock.
          </p>
        </div>
      </div>

      <div className="max-w-7xl mx-auto px-4 sm:px-6 py-6">
        <MovementsClient initialData={initialData} warehouses={warehouses} />
      </div>
    </div>
  );
}
