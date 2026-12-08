'use client';

// ─────────────────────────────────────────────────────────────────────────────
// « Business at a glance » — §27, et le Daily Brief du §40
//
// Deux composants, une même intention : donner l'état du commerce en quelques
// secondes.
//
//   ExecutiveSummary  §27 · six indicateurs au plus, « seulement ceux
//                     réellement utiles ». Une carte à lignes, pas six cartes :
//                     six cartes en tête d'écran, c'est déjà la grille de vingt
//                     que le §3 interdit.
//   DailyBrief        §40 · cinq lignes de deux mots. « Le propriétaire doit
//                     pouvoir comprendre l'état du business en 15 secondes. »
//
// Le §44 est la raison d'être de ce fichier : « Elit doit afficher plus
// d'informations grâce à la progressive disclosure », pas grâce à la densité.
// Ce bloc est le niveau 1 ; tout le reste de l'écran en est le drill-down.
// ─────────────────────────────────────────────────────────────────────────────

import Link from 'next/link';
import { TrendingUp } from 'lucide-react';
import { Card, Money } from '../../ds';
import { cn } from '../../../lib/utils';
import { DeltaPill } from './KpiCard';
import type { BriefLine } from '../narrative';

export type SummaryItem = {
  key: string;
  label: string;
  value: number;
  unit?: 'money' | 'count' | 'percent';
  currency?: string;
  deltaPercent?: number | null;
  href?: string;
};

export function ExecutiveSummary({
  items,
  loading = false,
}: {
  items: SummaryItem[];
  loading?: boolean;
}) {
  if (loading) {
    return (
      <div className="scrollbar-none -mx-4 flex snap-x gap-3 overflow-x-auto px-4 pb-2 sm:mx-0 sm:grid sm:grid-cols-2 sm:overflow-visible sm:px-0 sm:pb-0 lg:grid-cols-3" aria-hidden>
        {[0, 1, 2, 3].map((i) => (
          <Card key={i} className="min-w-[78vw] snap-start space-y-3 p-4 sm:min-w-0">
            <span className="pp-skeleton block h-4 w-24 rounded-control" />
            <span className="pp-skeleton block h-7 w-36 rounded-control" />
            <span className="pp-skeleton block h-5 w-20 rounded-pill" />
          </Card>
        ))}
      </div>
    );
  }

  return (
    <div className="scrollbar-none -mx-4 flex snap-x gap-3 overflow-x-auto px-4 pb-2 sm:mx-0 sm:grid sm:grid-cols-2 sm:overflow-visible sm:px-0 sm:pb-0 lg:grid-cols-3">
      {items.map((item) => {
        const content = (
          <Card interactive={Boolean(item.href)} className="flex min-h-36 min-w-[78vw] snap-start flex-col justify-between gap-3 p-4 sm:min-w-0">
            <div className="flex items-center justify-between gap-3">
              <span className="min-w-0 truncate text-note font-semibold uppercase tracking-wide text-muted dark:text-dark-muted">
                {item.label}
              </span>
              <span className="flex h-8 w-8 flex-shrink-0 items-center justify-center rounded-pill bg-accent-sub text-primary dark:bg-white/10 dark:text-accent">
                <TrendingUp className="h-4 w-4" strokeWidth={1.8} aria-hidden />
              </span>
            </div>
            <div className="flex flex-wrap items-end justify-between gap-2">
              {item.unit === 'count' ? (
                <span className="amount text-amount font-semibold text-primary dark:text-dark-text">
                  {new Intl.NumberFormat('fr-HT').format(Math.round(item.value))}
                </span>
              ) : item.unit === 'percent' ? (
                <span className="amount text-amount font-semibold text-primary dark:text-dark-text">
                  {item.value.toFixed(1)} %
                </span>
              ) : (
                <Money value={item.value} currency={item.currency ?? 'HTG'} size="amount" />
              )}
              {item.deltaPercent != null && <DeltaPill percent={item.deltaPercent} />}
            </div>
          </Card>
        );
        return (
          <div key={item.key} className="snap-start">
            {item.href ? <Link href={item.href} className="block h-full">{content}</Link> : content}
          </div>
        );
      })}
    </div>
  );
}

const TONE_MARK: Record<BriefLine['tone'], string> = {
  neutral: '·', success: '✓', warning: '⚠', danger: '●',
};

const TONE_CLASS: Record<BriefLine['tone'], string> = {
  neutral: 'text-muted',
  success: 'text-success',
  warning: 'text-warning',
  danger:  'text-danger',
};

/**
 * Le brief du jour. Une rangée de pastilles qui défile horizontalement sur
 * mobile — une seule direction de défilement (§5.3 de la constitution).
 */
export function DailyBrief({ lines, loading = false }: { lines: BriefLine[]; loading?: boolean }) {
  if (loading) {
    return <span className="pp-skeleton block h-10 rounded-surface" aria-hidden />;
  }
  if (lines.length === 0) return null;

  return (
    <div className="scrollbar-none flex gap-2 overflow-x-auto pb-1">
      {lines.map((line) => (
        <span
          key={line.id}
          className="inline-flex flex-shrink-0 items-center gap-2 rounded-pill border border-border bg-white px-3 py-2 text-note dark:border-dark-border dark:bg-dark-surface"
        >
          <span className={cn('font-bold', TONE_CLASS[line.tone])} aria-hidden>
            {TONE_MARK[line.tone]}
          </span>
          <span className="text-muted dark:text-dark-muted">{line.label}</span>
          <span className="amount font-bold text-primary dark:text-dark-text">{line.value}</span>
        </span>
      ))}
    </div>
  );
}
