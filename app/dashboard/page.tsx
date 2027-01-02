'use client';

import { useEffect, useState } from 'react';
import { useSearchParams } from 'next/navigation';

import { ProtectedRoute } from '../../components/ProtectedRoute';
import { Card } from '../../components/ds/Card';
import { FeaturedCard } from '../../components/ds/FeaturedCard';
import { ListRow } from '../../components/ds/ListRow';
import { ProgressBar } from '../../components/ds/ProgressBar';
import { Button } from '../../components/ds/Button';
import { RoundButton } from '../../components/ds/RoundButton';
import { FilterPills } from '../../components/ds/FilterPills';
import { Badge } from '../../components/ds/Badge';
import { PeriodBars } from '../../components/ds/PeriodBars';
import { SegmentedTabs } from '../../components/ds/SegmentedTabs';
import { useLanguage } from '../../components/LanguageWrapper';
import { useCompanyContext } from '../../contexts/CompanyContext';

import {
  dashboardKPIs,
  dashboardInventoryAlert,
  dashboardGoal,
  profitabilityRanking,
  todaySales,
  demoBusiness,
} from '../../lib/fixtures/demo-boutique-marie';

export default function DashboardPage() {
  return (
    <ProtectedRoute>
      <DashboardInner />
    </ProtectedRoute>
  );
}

function DashboardInner() {
  const { t } = useLanguage();
  const searchParams = useSearchParams();
  const showWelcome = searchParams.get('welcome') === '1';

  const { company } = useCompanyContext();
  const [tab, setTab] = useState<'aperçu' | 'ventes' | 'stock'>('aperçu');
  const [mobileTab, setMobileTab] = useState<'ventes-du-jour' | 'profit' | 'caisse' | 'creances'>('ventes-du-jour');

  const isMobile = typeof window !== 'undefined' && window.innerWidth < 768;

  if (showWelcome) {
    return (
      <div className="min-h-screen bg-transparent flex items-center justify-center px-4">
        <div className="max-w-2xl bg-white rounded-panel shadow-pop p-6 dark:bg-surface2ark-surface">
          <h1 className="text-screen font-semibold text-primary mb-4">Bienvenue, {company?.name ?? 'Marie'}</h1>
          <p className="text-body text-text2 mb-6">
            Votre tableau de bord est prêt. Commencez par enregistrer votre première vente.
          </p>
          <Button variant="accent" size="lg" className="w-full">
            Nouvelle vente
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-transparent text-text dark:text-dark-text">
      {!isMobile && (
        <div className="mx-auto max-w-7xl px-4 pb-32 pt-6 sm:px-6 lg:px-8">
          <div className="flex flex-col lg:flex-row lg:items-start lg:justify-between gap-4 mb-6">
            <div className="flex-1">
              <div className="text-muted text-note">{t({ fr: 'Jeudi 3 déc. · 3 créances arrivent à échéance cette semaine', ht: 'Jedi 3 des. · 3 kreans ap vini ekché sa semèn la' })}</div>
              <h1 className="text-screen font-semibold text-primary mt-1">{t({ fr: 'Bonjour, Marie', ht: 'Bonjou, Marie' })}</h1>
            </div>
            <div className="flex items-center gap-2">
              <Button variant="outline" size="sm">{t({ fr: 'Ajouter une dépense', ht: 'Ajoute yon depans' })}</Button>
              <SegmentedTabs
                items={[
                  { value: 'ce-mois', label: t({ fr: 'Ce mois', ht: 'Semèn sa' }) },
                  { value: 'mois-prec', label: t({ fr: 'Mois préc.', ht: 'Semèn pasé' }) },
                ]}
                value="ce-mois"
                onChange={() => {}}
              />
            </div>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
            {dashboardKPIs.map((kpi) => (
              <Card key={kpi.label} padding="lg" className="h-48">
                <div className="flex items-start justify-between">
                  <div>
                    <div className="text-muted text-note">{kpi.label}</div>
                    <div className="text-card font-semibold mt-1">{kpi.value} {kpi.unit}</div>
                    <div className={`text-[11px] ${kpi.variationType === 'positive' ? 'text-success' : 'text-danger'} mt-0.5`}>
                      {kpi.variation}
                    </div>
                  </div>
                  <div className="flex items-center gap-1">
                    <Badge tone={kpi.variationType === 'positive' ? 'success' : 'danger'}>
                      {kpi.variationType === 'positive' ? '↑' : '↓'} {kpi.variation}
                    </Badge>
                  </div>
                </div>
                <div className="mt-3 h-1">
                  <div className="h-full bg-surface2 rounded-full">
                    <div className="h-full bg-accent rounded-full" style={{ width: '65%' }} />
                  </div>
                </div>
              </Card>
            ))}
          </div>
          <div className="grid grid-cols-1 lg:grid-cols-3 gap-4 mb-6">
            <Card padding="lg" className="lg:col-span-2 h-[400px]">
              <div className="flex items-center justify-between mb-4">
                <div className="text-card font-semibold">Ventes et dépenses</div>
                <FilterPills
                  items={[
                    { value: 'mensuel', label: t({ fr: 'Mensuel', ht: 'Mensenl' }) },
                    { value: 'hebdo', label: t({ fr: 'Hebdo', ht: 'Semanè' }) },
                    { value: 'jour', label: t({ fr: 'Jour', ht: 'Jour' }) },
                  ]}
                  value="mensuel"
                  onChange={() => {}}
                />
              </div>
              <div className="h-[240px]">
                <PeriodBars
                  data={[
                    { label: 'Juil.', value: 210000 },
                    { label: 'Août.', value: 180000 },
                    { label: 'Sep.', value: 195000 },
                    { label: 'Oct.', value: 220000 },
                    { label: 'Nov.', value: 244000 },
                    { label: 'Déc.', value: 0 },
                  ]}
                />
              </div>
            </Card>
            <Card padding="md" className="bg-[#0B2340] text-white">
              <div className="flex items-start justify-between">
                <div>
                  <div className="text-warning font-bold text-xs uppercase tracking-wider">Rupture imminente</div>
                  <div className="text-white font-semibold text-xl mt-1">6 unités</div>
                  <div className="text-lime-300 text-[11px] mt-0.5">≈ 3 jours de vente</div>
                </div>
                <img src="/placeholder.svg?w=104&h=128" alt="Café" className="w-20 h-28 rounded-md object-cover" />
              </div>
              <div className="mt-4 flex justify-end">
                <Button variant="accent" size="sm" className="px-3 py-1 text-[11px]">
                  Commander
                </Button>
              </div>
            </Card>
            <Card padding="md" className="h-[240px]">
              <div className="flex items-center justify-between mb-4">
                <div className="text-card font-semibold">{dashboardGoal.title}</div>
                <Badge tone="info">{Math.round(dashboardGoal.percent)} %</Badge>
              </div>
              <div className="flex items-center gap-4">
                <div className="flex-1">
                  <ProgressBar value={dashboardGoal.percent} color="emerald" className="h-6" />
                  <div className="flex justify-between text-[11px] text-muted mt-1">
                    <span>{dashboardGoal.reached}</span>
                    <span>{dashboardGoal.target}</span>
                  </div>
                </div>
                <div className="text-right">
                  <div className="text-3xl font-hero text-primary">{dashboardGoal.percent}%</div>
                  <div className="text-[11px] text-muted">du objectif mensuel</div>
                </div>
              </div>
            </Card>
          </div>
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
            <Card padding="lg">
              <div className="flex items-center justify-between mb-4">
                <div className="text-card font-semibold">Meilleurs produits</div>
                <div className="text-[11px] text-muted">Top 5 · novembre</div>
              </div>
              <div className="space-y-2">
                {profitabilityRanking.slice(0, 5).map((p, i) => (
                  <div key={p.name} className="flex items-center gap-3">
                    <div className="w-6 text-[11px] text-muted text-center">{p.rank}</div>
                    <div className="flex-1 min-w-0">
                      <div className="text-card font-semibold text-[12px]">{p.name}</div>
                      <div className="text-[11px] text-muted">{p.sales} ventes · {p.share} %</div>
                    </div>
                    <div className="w-24 h-1.5 bg-surface2 rounded-full">
                      <div className={`h-full bg-accent rounded-full`} style={{ width: `${p.share * 2.5}%` }} />
                    </div>
                    <div className="text-card font-semibold text-[12px]">{p.margin} %</div>
                  </div>
                ))}
              </div>
            </Card>
            <Card padding="lg">
              <div className="flex items-center justify-between mb-4">
                <div className="text-card font-semibold">À faire</div>
                <Badge tone="danger">3</Badge>
              </div>
              <div className="space-y-3">
                <ListRow
                  title="Relancer Rose-Marie L."
                  subtitle="2 400 HTG · créance en retard"
                  action={<Button variant="accent" size="sm" className="px-2 py-1 text-[11px]">Relancer</Button>}
                />
                <ListRow
                  title="Confirmer commande n° 1042"
                  subtitle="4 800 HTG · attend validation"
                  action={<Button variant="accent" size="sm" className="px-2 py-1 text-[11px]">Confirmer</Button>}
                />
                <ListRow
                  title="Rapprocher MonCash 1 125 HTG"
                  subtitle="Paiement reçu · non rapproché"
                  action={<Button variant="accent" size="sm" className="px-2 py-1 text-[11px]">Rapprocher</Button>}
                />
              </div>
            </Card>
          </div>
        </div>
      )}
      {isMobile && (
        <div className="min-h-screen bg-transparent text-text dark:text-dark-text">
          <div className="px-4 pt-4 pb-2">
            <div className="flex items-center gap-3">
              <div className="h-11 w-11 rounded-full bg-accent-sub text-primary flex items-center justify-center font-bold text-lg">
                MJ
              </div>
              <div className="flex-1 min-w-0">
                <div className="text-card font-bold text-lg">Bonjour, Marie</div>
                <div className="text-muted text-note">Jeudi 3 déc. · Boutique Les Cayes</div>
              </div>
              <div className="flex items-center gap-2">
                <RoundButton variant="ghost" size="sm" icon={<svg className="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><circle cx="11" cy="11" r="8"/><path d="M21 21l-6-6m6-6l-6 6"/></svg>} />
                <RoundButton variant="ghost" size="sm" icon={<svg className="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M18 3a6 6 0 010 12v3a6 6 0 01-6-6H6a6 6 0 01-6 6v3a6 6 0 0112 0z"/></svg>} />
              </div>
            </div>
            <div className="flex gap-2 mt-3">
              <Button variant="accent" size="lg" className="w-1/2 flex-1" onClick={() => {}}>
                <span className="flex items-center justify-center gap-2">
                  <svg className="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>
                  Nouvelle vente
                </span>
              </Button>
              <Button variant="soft" size="lg" className="w-1/2 flex-1" onClick={() => {}}>
                Ajouter une dépense
              </Button>
            </div>
          </div>
          <div className="px-4 pt-3">
            <div className="bg-warning-sub text-warning rounded-card px-3 py-2 flex items-center gap-2">
              <span className="w-2 h-2 rounded-full bg-warning"></span>
              <span className="text-[11px] font-semibold">Hors ligne · 2 ventes en attente de synchro</span>
            </div>
          </div>
          <div className="px-4 pt-4">
            <div className="relative mb-4">
              <input
                type="text"
                placeholder="Rechercher ou scanner"
                className="w-full px-4 py-3 rounded-card bg-surface border border-border text-text dark:bg-surface2ark-surface dark:text-dark-text focus:ring-2 focus:ring-accent"
              />
            </div>
            <FeaturedCard className="mb-4">
              <div className="flex items-start justify-between">
                <div>
                  <div className="text-accent font-bold text-[11px] uppercase tracking-wider">Ventes du jour</div>
                  <div className="text-white font-hero text-3xl mt-1">48 500 HTG</div>
                  <div className="flex items-center gap-1 mt-1">
                    <Badge tone="success">↑ 14 %</Badge>
                    <span className="text-accent-tint text-[11px]">vs hier · 42 500</span>
                  </div>
                </div>
                <div className="flex items-end gap-2">
                  <Badge tone="warning">Aujourd'hui</Badge>
                </div>
              </div>
              <div className="mt-4 flex items-end h-24">
                <div className="flex items-end gap-1 h-full">
                  {[45, 62, 38, 71, 55, 88, 48].map((v, i) => (
                    <div key={i} className="w-5 bg-lime rounded-t-sm" style={{ height: `${v}%` }} />
                  ))}
                </div>
              </div>
            </FeaturedCard>
            <div className="grid grid-cols-2 gap-3 mb-4">
              {[
                { label: 'Profit net', value: '12 800', unit: 'HTG' },
                { label: 'Argent en caisse', value: '85 300', unit: 'HTG' },
                { label: 'Créances', value: '3 clients', unit: '' },
                { label: 'Alertes stock', value: '3 critiques', unit: '' },
              ].map((k) => (
                <Card key={k.label} padding="md" className="h-32">
                  <div className="text-muted text-note">{k.label}</div>
                  <div className="text-card font-bold text-xl mt-1">{k.value} {k.unit}</div>
                </Card>
              ))}
            </div>
            <Card padding="md">
              <div className="text-card font-semibold mb-3">Ventes · 7 jours</div>
              <PeriodBars
                data={[
                  { label: 'Ven.', value: 32000 },
                  { label: 'Sam.', value: 41000 },
                  { label: 'Dim.', value: 28000 },
                  { label: 'Lun.', value: 35000 },
                  { label: 'Mar.', value: 42000 },
                  { label: 'Mer.', value: 39000 },
                  { label: 'Auj.', value: 48500 },
                ]}
                currentIndex={6}
              />
            </Card>
            <Card padding="md" className="bg-[#0B2340] text-white">
              <div className="flex items-start justify-between">
                <div>
                  <div className="text-warning font-bold text-xs uppercase tracking-wider">Rupture imminente</div>
                  <div className="text-white font-semibold text-xl mt-1">6 unités</div>
                  <div className="text-lime-300 text-[11px] mt-0.5">≈ 3 jours de vente</div>
                </div>
                <img src="/placeholder.svg?w=104&h=128" alt="Café" className="w-20 h-28 rounded-md object-cover" />
              </div>
              <div className="mt-4 flex justify-end">
                <Button variant="accent" size="sm" className="px-3 py-1 text-[11px]">
                  Commander
                </Button>
              </div>
            </Card>
            <Card padding="md">
              <div className="text-card font-semibold mb-3">Objectif du mois</div>
              <div className="flex items-center justify-between">
                <div className="text-3xl font-hero text-primary">{dashboardGoal.percent}%</div>
                <div className="w-24 h-24 relative">
                  <svg className="w-full h-full transform -rotate-90">
                    <circle cx="50" cy="50" r="42" stroke="#EDF1F4" strokeWidth="8" fill="none" />
                    <circle
                      cx="50"
                      cy="50"
                      r="42"
                      stroke="#50C878"
                      strokeWidth="8"
                      fill="none"
                      strokeDasharray="264"
                      strokeDashoffset={264 - (69.8 / 100) * 264}
                      strokeLinecap="round"
                      style={{ transition: 'stroke-dashoffset 0.8s ease' }}
                    />
                  </svg>
                  <div className="absolute inset-0 flex items-center justify-center">
                    <div className="text-primary font-bold text-lg">69,8 %</div>
                  </div>
                </div>
              </div>
              <div className="mt-2 flex justify-between text-[11px] text-muted">
                <span>{dashboardGoal.reached}</span>
                <span>{dashboardGoal.target}</span>
              </div>
            </Card>
            <Card padding="md">
              <div className="flex items-start justify-between">
                <div>
                  <div className="text-muted text-note">ProfitPilot vous conseille</div>
                  <div className="text-card font-semibold text-lg">Savon Karité génère 34 % de votre marge</div>
                </div>
                <div className="w-12 h-12 rounded-full bg-accent-sub text-primary flex items-center justify-center">
                  <svg className="w-6 h-6" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M12 2l3.09 6.26L22 9.27l-5 4.87L18 21l-7-4.13L5 21l1.94-5.33L7 9.27l5-4.87z"/></svg>
                </div>
              </div>
              <div className="mt-3">
                <Button variant="accent" size="sm" className="w-full" onClick={() => {}}>
                  Voir l'analyse
                </Button>
              </div>
              <div className="mt-3 flex items-center gap-2">
                <div className="w-1/2 h-2 bg-[#EDF1F4] rounded-full">
                  <div className="h-full bg-lime rounded-full" style={{ width: '34%' }} />
                </div>
                <span className="text-[11px] text-muted">Anneau 34 %</span>
              </div>
            </Card>
            <Card padding="md">
              <div className="flex items-center justify-between mb-3">
                <div className="text-card font-semibold">À faire</div>
                <Badge tone="danger">3</Badge>
              </div>
              <div className="space-y-2">
                <ListRow
                  title="Relancer Rose-Marie L."
                  subtitle="2 400 HTG · créance en retard"
                  action={<Button variant="accent" size="sm" className="px-2 py-1 text-[11px]">Relancer</Button>}
                />
                <ListRow
                  title="Confirmer commande n° 1042"
                  subtitle="4 800 HTG · attend validation"
                  action={<Button variant="accent" size="sm" className="px-2 py-1 text-[11px]">Confirmer</Button>}
                />
                <ListRow
                  title="Rapprocher MonCash 1 125 HTG"
                  subtitle="Paiement reçu · non rapproché"
                  action={<Button variant="accent" size="sm" className="px-2 py-1 text-[11px]">Rapprocher</Button>}
                />
              </div>
            </Card>
            <Card padding="md">
              <div className="text-card font-semibold mb-3">Activité récente</div>
              <div className="space-y-2">
                <ListRow
                  title="Vente +5 200 HTG"
                  subtitle="Nouvelle vente · il y a 12 min"
                  action={<span className="text-success font-bold text-[11px]">+5 200</span>}
                />
                <ListRow
                  title="Crédit remboursé +3 000 HTG"
                  subtitle="Jean-Pierre D. · il y a 2 h"
                  action={<span className="text-success font-bold text-[11px]">+3 000</span>}
                />
                <ListRow
                  title="Stock bas"
                  subtitle="Café · 6 unités restantes"
                  action={<span className="text-danger font-bold text-[11px]">⚠</span>}
                />
              </div>
            </Card>
          </div>
        </div>
      )}
    </div>
  );
}




