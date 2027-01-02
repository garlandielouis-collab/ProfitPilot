'use client';

import { useState } from 'react';
import { useSearchParams } from 'next/navigation';

import { ProtectedRoute } from '../../components/ProtectedRoute';
import { Card } from '../../components/ds/Card';
import { Button } from '../../components/ds/Button';
import { RoundButton } from '../../components/ds/RoundButton';
import { FilterPills } from '../../components/ds/FilterPills';
import { ListRow } from '../../components/ds/ListRow';
import { Badge } from '../../components/ds/Badge';
import { useLanguage } from '../../components/LanguageWrapper';

import { todaySales } from '../../lib/fixtures/demo-boutique-marie';

export default function SalesPage() {
  return (
    <ProtectedRoute>
      <SalesInner />
    </ProtectedRoute>
  );
}

function SalesInner() {
  const { t } = useLanguage();
  const searchParams = useSearchParams();
  const [tab, setTab] = useState<'caisse' | 'historique' | 'factures'>('caisse');
  const [offline, setOffline] = useState(false);
  const [pendingCount, setPendingCount] = useState(2);

  const isMobile = typeof window !== 'undefined' && window.innerWidth < 768;

  if (isMobile) {
    return (
      <div className="min-h-screen bg-transparent text-text dark:text-dark-text px-4 pt-4 pb-24">
        <div className="flex items-center justify-between mb-3">
          <button className="pressable text-primary font-bold text-lg" onClick={() => {}}>
            ‹ Plus
          </button>
          <div className="text-card font-bold text-lg">Nouvelle vente</div>
          <div className="flex items-center gap-2">
            <RoundButton variant="outline" size="sm" icon={<svg className="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><circle cx="11" cy="11" r="8"/><path d="M21 21l-6-6m6-6l-6 6"/></svg>} />
            <RoundButton variant="outline" size="sm" icon={<svg className="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M18 3a6 6 0 010 12v3a6 6 0 01-6-6H6a6 6 0 01-6 6v3a6 6 0 0112 0z"/></svg>} />
          </div>
        </div>
        <div className="bg-warning-sub text-warning rounded-card px-3 py-2 flex items-center gap-2 mb-3">
          <span className="w-2 h-2 rounded-full bg-warning"></span>
          <span className="text-[11px] font-semibold">Hors ligne · {pendingCount} ventes en attente de synchro</span>
        </div>
        <div className="relative">
          <input
            type="text"
            placeholder="Rechercher ou scanner"
            className="w-full px-4 py-3 rounded-card bg-surface border border-border text-text dark:bg-surface2ark-surface dark:text-dark-text focus:ring-2 focus:ring-accent"
          />
        </div>
        <div className="grid grid-cols-3 gap-3 mb-4">
          {['KA-001', 'KA-002', 'KA-003', 'KA-004', 'KA-005', 'KA-006', 'KA-007', 'KA-008', 'KA-009'].map((p) => (
            <button key={p} className="aspect-square rounded-card bg-surface border border-border p-3 flex flex-col items-center gap-2 text-text dark:bg-surface2ark-surface dark:text-dark-text hover:bg-surface2">
              <div className="w-10 h-10 bg-surface2 rounded-sm flex items-center justify-center text-muted">📦</div>
              <div className="text-[11px] font-semibold text-center">{p}</div>
              <div className="text-[11px] text-muted">250 HTG</div>
              <div className="text-success font-bold text-[11px]">2</div>
            </button>
          ))}
        </div>
        <div className="border-t border-border pt-3 pb-2 flex items-center justify-between px-1">
          <div className="flex items-center gap-2">
            <span className="text-card font-bold">4</span>
            <span className="text-muted text-note">articles</span>
          </div>
          <div className="text-card font-bold">2 300 HTG</div>
          <Button variant="accent" size="sm" className="px-4 py-2 text-[12px]" onClick={() => {}}>
            Voir le panier
          </Button>
        </div>
        <div className="fixed bottom-4 left-1/2 -translate-x-1/2">
          <Button variant="accent" size="lg" className="w-full" onClick={() => {}}>
            Encaisser 2 300 HTG
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-transparent text-text dark:text-dark-text px-4 pb-32 pt-6 sm:px-6 lg:px-8">
      <div className="flex flex-col lg:flex-row lg:items-start lg:justify-between gap-4 mb-6">
        <div className="flex-1">
          <div className="text-muted text-note">Caisse rapide · scan de codes-barres · fonctionne hors ligne</div>
          <h1 className="text-screen font-semibold text-primary mt-1">Ventes</h1>
        </div>
        <div className="flex items-center gap-2">
          <Badge tone={offline ? 'danger' : 'success'}>
            {offline ? 'Hors ligne' : 'En ligne'} · {pendingCount} ventes en attente
          </Badge>
          <Button variant="outline" size="sm" icon={<svg className="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M21 21l-6-6m6-6l-6 6"/></svg>}>
          <span className="sr-only">Rechercher</span>
        </Button>
        </div>
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-12 gap-4">
        {/* Colonne gauche : produits + ventes du jour */}
        <div className="lg:col-span-4">
          <div className="flex items-center gap-2 mb-3">
            <input
              type="text"
              placeholder="Rechercher ou scanner un produit"
              className="w-full px-3 py-2 rounded-card bg-surface border border-border text-text dark:bg-surface2ark-surface dark:text-dark-text focus:ring-2 focus:ring-accent"
            />
            <Button variant="outline" size="sm" icon={<svg className="w-4 h-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M21 21l-6-6m6-6l-6 6"/></svg>}>
          <span className="sr-only">Rechercher</span>
        </Button>
          </div>
          <div className="grid grid-cols-4 gap-2 mb-4">
            {todaySales.slice(0, 8).map((s) => (
              <button key={s.time} className="aspect-square rounded-card bg-surface border border-border p-2 flex flex-col items-center gap-1 text-text dark:bg-surface2ark-surface dark:text-dark-text hover:bg-surface2">
                <div className="w-8 h-8 bg-surface2 rounded-sm flex items-center justify-center text-muted">📦</div>
                <div className="text-[10px] font-semibold text-center">{s.time}</div>
                <div className="text-[10px] text-muted">{s.method}</div>
                <div className="text-[10px] text-success font-bold">{s.amount}</div>
              </button>
            ))}
          </div>
          <Card padding="md">
            <div className="p-4">
              <div className="text-card font-semibold mb-3">Ventes du jour</div>
              <div className="space-y-2">
                {todaySales.map((s) => (
                  <ListRow
                    key={s.time}
                    title={s.time}
                    subtitle={s.method}
                    value={s.amount}
                    action={<Badge tone={s.status === 'Synchronisée' ? 'success' : 'warning'}>{s.status}</Badge>}
                  />
                ))}
              </div>
            </div>
          </Card>
        </div>

        {/* Colonne droite : ticket */}
        <div className="lg:col-span-8">
          <Card padding="lg" className="h-[600px]">
            <div className="flex items-center justify-between mb-4">
              <div className="text-card font-semibold">Vente n° 2041</div>
              <div className="flex items-center gap-2">
                <Badge tone="warning">Hors ligne</Badge>
                <span className="text-muted text-[11px]">Client comptoir</span>
              </div>
            </div>
            <div className="flex flex-col gap-2">
              <div className="flex justify-between">
                <span className="text-body">Sous-total</span>
                <span className="text-card font-bold">2 300 HTG</span>
              </div>
              <div className="flex justify-between">
                <span className="text-body text-muted">Remise 5 %</span>
                <span className="text-danger font-bold text-[11px]">− 115 HTG</span>
              </div>
              <div className="flex justify-between border-t border-border pt-2">
                <span className="text-card font-bold">Total</span>
                <span className="text-2xl font-hero text-primary">2 185 HTG</span>
              </div>
            </div>
            <div className="mt-4">
              <div className="text-muted text-note mb-2">Paiement</div>
              <div className="flex gap-2">
                <Button variant="outline" size="lg" className="flex-1" onClick={() => {}}>
                  Espèces
                </Button>
                <Button variant="outline" size="lg" className="flex-1" onClick={() => {}}>
                  MonCash
                </Button>
                <Button variant="outline" size="lg" className="flex-1" onClick={() => {}}>
                  NatCash
                </Button>
                <Button variant="outline" size="lg" className="flex-1" onClick={() => {}}>
                  Crédit
                </Button>
              </div>
            </div>
            <div className="mt-6">
              <Button variant="accent" size="lg" className="w-full" onClick={() => {}}>
                Encaisser 2 185 HTG
              </Button>
              <div className="mt-3 flex gap-2">
                <Button variant="outline" size="sm" onClick={() => {}}>
                  Facture
                </Button>
                <Button variant="outline" size="sm" onClick={() => {}}>
                  Reçu WhatsApp
                </Button>
              </div>
            </div>
          </Card>
        </div>
      </div>
    </div>
  );
}



