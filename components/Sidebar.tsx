'use client';

import Link from 'next/link';
import { useState } from 'react';
import {
  BarChart3, Building2, ChevronDown, Settings2, ShoppingBag, Sparkles, Wallet,
  type LucideIcon,
} from 'lucide-react';
import { ALL_ENTRIES, ROUTE_FEATURE, type Entry } from './nav';
import { PlanTag, useIsLocked } from './PlanLock';
import { useLanguage } from './LanguageWrapper';
import { CompanySwitcher } from './CompanySwitcher';
import { cn } from '../lib/utils';

const ESSENTIAL_HREFS = [
  '/dashboard',
  '/sales',
  '/customers',
  '/products',
  '/purchases',
  '/inventory',
];

type Module = {
  id: string;
  label: { fr: string; ht: string };
  icon: LucideIcon;
  tone: string;
  entries: string[];
};

const MODULES: Module[] = [
  {
    id: 'finances',
    label: { fr: 'Finances', ht: 'Finans' },
    icon: Wallet,
    tone: 'bg-warning-sub text-warning',
    entries: ['/creances', '/expenses', '/dettes', '/suppliers'],
  },
  {
    id: 'boutique',
    label: { fr: 'Boutique en ligne', ht: 'Boutik anliy' },
    icon: ShoppingBag,
    tone: 'bg-info-sub text-info',
    entries: [
      '/boutique', '/boutique/builder', '/boutique/lancement',
      '/boutique/merchandising', '/boutique/avis',
    ],
  },
  {
    id: 'analyse',
    label: { fr: 'Analyse', ht: 'Analiz' },
    icon: BarChart3,
    tone: 'bg-slate-100 text-slate-600',
    entries: [
      '/rapports', '/rapports/comptabilite', '/rentabilite',
      '/analytics', '/rapports/credit',
    ],
  },
  {
    id: 'organisation',
    label: { fr: 'Organisation', ht: 'Òganizasyon' },
    icon: Building2,
    tone: 'bg-success-sub text-success',
    entries: [
      '/documents', '/entreprises', '/employes', '/roles',
      '/notifications', '/activity', '/parrainage',
    ],
  },
  {
    id: 'reglages',
    label: { fr: 'Réglages', ht: 'Paramèt' },
    icon: Settings2,
    tone: 'bg-slate-100 text-slate-600',
    entries: ['/backup', '/security', '/automation', '/api-access', '/pricing', '/settings'],
  },
];

const ENTRY_BY_HREF = new Map(ALL_ENTRIES.map((entry) => [entry.href, entry]));

function entriesFor(hrefs: string[]): Entry[] {
  return hrefs.flatMap((href) => {
    const entry = ENTRY_BY_HREF.get(href);
    return entry ? [entry] : [];
  });
}

function routeIsActive(href: string, pathname: string | null): boolean {
  return pathname === href || Boolean(pathname?.startsWith(`${href}/`));
}

function activeModule(pathname: string | null): string | null {
  return MODULES.find((module) => module.entries.some((href) => routeIsActive(href, pathname)))?.id ?? null;
}

export function Sidebar({
  pathname,
  onNewSale,
}: {
  pathname: string | null;
  onNewSale: () => void;
}) {
  const { t } = useLanguage();
  const [openModule, setOpenModule] = useState<string | null>(() => activeModule(pathname));

  return (
    <aside className="hidden w-[304px] flex-shrink-0 px-6 py-6 lg:block">
      <div className="sticky top-6 flex h-[calc(100vh-3rem)] flex-col overflow-hidden rounded-surface bg-white shadow-pop dark:bg-dark-surface">
        <div className="pt-2">
          <CompanySwitcher />
        </div>

        <div className="scrollbar-none flex-1 overflow-y-auto px-4 pb-4">
          <SectionLabel>{t({ fr: 'Essentiel', ht: 'Esansyèl' })}</SectionLabel>
          <nav aria-label={t({ fr: 'Navigation essentielle', ht: 'Navigasyon esansyèl' })}>
            <ul className="space-y-1">
              {entriesFor(ESSENTIAL_HREFS).map((entry, index) => (
                <EssentialItem key={entry.href} entry={entry} pathname={pathname} tone={index} />
              ))}
            </ul>
          </nav>

          <Link
            href="/ai-assistant"
            className={cn(
              'pressable mt-3 flex min-h-14 items-center gap-3 rounded-surface bg-primary px-3 text-white shadow-card',
              routeIsActive('/ai-assistant', pathname) && 'ring-2 ring-accent',
            )}
          >
            <span className="flex h-9 w-9 items-center justify-center rounded-control bg-white/10 text-accent">
              <Sparkles className="h-5 w-5" strokeWidth={2} aria-hidden />
            </span>
            <span className="min-w-0 flex-1">
              <span className="block text-body font-bold">Pilot AI</span>
              <span className="block truncate text-note text-white/65">
                {t({ fr: 'Demandez quoi faire', ht: 'Mande kisa pou w fè' })}
              </span>
            </span>
          </Link>

          <SectionLabel>{t({ fr: 'Modules', ht: 'Modil yo' })}</SectionLabel>
          <nav className="space-y-2" aria-label={t({ fr: 'Modules', ht: 'Modil yo' })}>
            {MODULES.map((module) => (
              <ModuleGroup
                key={module.id}
                module={module}
                pathname={pathname}
                open={openModule === module.id}
                onToggle={() => setOpenModule((current) => current === module.id ? null : module.id)}
              />
            ))}
          </nav>
        </div>

        <div className="m-4 mt-0 rounded-surface bg-surface2 p-4 dark:bg-dark-surface2">
          <div className="flex items-center justify-between gap-3">
            <span className="text-note font-bold text-primary dark:text-dark-text">
              {t({ fr: 'Votre abonnement', ht: 'Abònman ou' })}
            </span>
            <span className="text-note text-muted dark:text-dark-muted">
              {t({ fr: 'Gérer', ht: 'Jere' })}
            </span>
          </div>
          <button
            type="button"
            onClick={onNewSale}
            className="pressable mt-3 flex min-h-touch w-full items-center justify-center rounded-pill bg-accent px-4 text-note font-bold text-accent-ink shadow-card"
          >
            {t({ fr: 'Nouvelle vente', ht: 'Nouvo vant' })}
          </button>
        </div>
      </div>
    </aside>
  );
}

function SectionLabel({ children }: { children: React.ReactNode }) {
  return <h2 className="mb-2 mt-5 px-2 text-note font-bold uppercase tracking-[0.1em] text-muted">{children}</h2>;
}

function EssentialItem({ entry, pathname, tone }: { entry: Entry; pathname: string | null; tone: number }) {
  const { t } = useLanguage();
  const Icon = entry.icon;
  const active = routeIsActive(entry.href, pathname);
  const tones = [
    'bg-accent-sub text-success',
    'bg-info-sub text-info',
    'bg-warning-sub text-warning',
    'bg-slate-100 text-slate-600',
    'bg-danger-sub text-danger',
    'bg-success-sub text-success',
  ];

  return (
    <li>
      <Link
        href={entry.href}
        aria-current={active ? 'page' : undefined}
        className={cn(
          'pressable flex min-h-touch items-center gap-3 rounded-control px-2 text-body transition-colors',
          active
            ? 'bg-accent-sub font-bold text-primary'
            : 'text-text2 hover:bg-surface dark:text-dark-text2 dark:hover:bg-white/5',
        )}
      >
        <span className={cn('flex h-8 w-8 flex-shrink-0 items-center justify-center rounded-control', tones[tone])}>
          <Icon className="h-4 w-4" strokeWidth={2} aria-hidden />
        </span>
        <span className="min-w-0 flex-1 truncate">{t(entry.label)}</span>
      </Link>
    </li>
  );
}

function ModuleGroup({
  module,
  pathname,
  open,
  onToggle,
}: {
  module: Module;
  pathname: string | null;
  open: boolean;
  onToggle: () => void;
}) {
  const { t } = useLanguage();
  const Icon = module.icon;
  const entries = entriesFor(module.entries);
  const active = entries.some((entry) => routeIsActive(entry.href, pathname));

  return (
    <div>
      <button
        type="button"
        onClick={onToggle}
        aria-expanded={open}
        className={cn(
          'pressable flex min-h-12 w-full items-center gap-3 rounded-control px-2 text-left',
          active ? 'bg-surface2 dark:bg-dark-surface2' : 'hover:bg-surface dark:hover:bg-white/5',
        )}
      >
        <span className={cn('flex h-8 w-8 flex-shrink-0 items-center justify-center rounded-control', module.tone)}>
          <Icon className="h-4 w-4" strokeWidth={2} aria-hidden />
        </span>
        <span className="min-w-0 flex-1 text-body font-bold text-primary dark:text-dark-text">
          {t(module.label)}
        </span>
        <span className="flex min-w-5 items-center justify-center rounded-pill bg-surface2 px-1.5 text-note font-bold text-text2 dark:bg-white/10 dark:text-dark-text2">
          {entries.length}
        </span>
        <ChevronDown className={cn('h-4 w-4 text-muted transition-transform duration-move', open && 'rotate-180')} aria-hidden />
      </button>

      {open && (
        <ul className="pp-enter ml-5 mt-1 space-y-1 border-l border-border pl-3 dark:border-dark-border">
          {entries.map((entry) => <ModuleItem key={entry.href} entry={entry} pathname={pathname} />)}
        </ul>
      )}
    </div>
  );
}

function ModuleItem({ entry, pathname }: { entry: Entry; pathname: string | null }) {
  const { t } = useLanguage();
  const active = routeIsActive(entry.href, pathname);
  const feature = ROUTE_FEATURE[entry.href];
  const locked = useIsLocked(feature);

  return (
    <li>
      <Link
        href={entry.href}
        aria-current={active ? 'page' : undefined}
        className={cn(
          'flex min-h-touch items-center gap-2 rounded-control px-3 text-note',
          active
            ? 'bg-accent-sub font-bold text-primary'
            : 'text-text2 hover:bg-surface dark:text-dark-text2 dark:hover:bg-white/5',
          locked && 'text-muted',
        )}
      >
        <span className="min-w-0 flex-1 truncate">{t(entry.label)}</span>
        <PlanTag feature={feature} />
      </Link>
    </li>
  );
}
