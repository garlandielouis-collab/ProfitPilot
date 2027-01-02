import { CalendarRange, ListChecks } from 'lucide-react';
import { pilotPeriodText, type PilotMessageMeta } from '../../lib/pilotMessage';
import { cn } from '../../lib/utils';

// ─────────────────────────────────────────────────────────────────────────────
// PilotContextNote — la trace de calcul d'une réponse PilotAI.
//
// Affichée sous les réponses assistant (page /ai-assistant ET bulle flottante)
// pour que le marchand voie toujours :
//   • la période exacte retenue (le libellé résolu côté serveur) ;
//   • la devise de tous les montants ;
//   • les indicateurs qui ont servi.
//
// Composant purement présentiel : les données viennent de `metadata` persistée
// par la route, normalisée par `normalizePilotMeta`. Aucun appel réseau.
// Les couleurs utilisent des neutres (noir/blanc avec opacité) pour rester
// lisibles sur les deux surfaces de bulle, en clair comme en sombre.
// ─────────────────────────────────────────────────────────────────────────────

export function PilotContextNote({
  meta,
  className,
}: {
  meta?: PilotMessageMeta;
  className?: string;
}) {
  if (!meta) return null;
  const period = pilotPeriodText(meta);
  const indicators = meta.indicators ?? [];
  const hasAnything = Boolean(period || meta.currency || indicators.length > 0);
  if (!hasAnything) return null;

  return (
    <div
      className={cn(
        'mt-2.5 border-t border-black/10 pt-2 dark:border-white/10',
        className,
      )}
      data-pilot-context-note
    >
      {(period || meta.currency) && (
        <div className="flex flex-wrap items-center gap-x-2 gap-y-1 text-[10px] font-semibold leading-4 opacity-75">
          {period && (
            <span className="inline-flex items-center gap-1">
              <CalendarRange className="h-3 w-3 flex-shrink-0" aria-hidden />
              <span>{period}</span>
            </span>
          )}
          {meta.currency && (
            <span className="rounded-pill bg-black/5 px-1.5 py-px text-[9px] font-bold tracking-wide dark:bg-white/10">
              {meta.currency}
            </span>
          )}
        </div>
      )}
      {indicators.length > 0 && (
        <p className="mt-1 flex items-start gap-1 text-[10px] font-normal leading-4 opacity-60">
          <ListChecks className="mt-px h-3 w-3 flex-shrink-0" aria-hidden />
          <span>{indicators.join(' · ')}</span>
        </p>
      )}
    </div>
  );
}
