'use client';

import { cn } from '../../lib/utils';

interface ModuleTileProps {
  icon: React.ReactNode;
  label: string;
  preview?: string;
  badge?: number;
  color?: 'green' | 'blue' | 'orange' | 'purple' | 'pink' | 'teal' | 'orange' | 'amber';
  onClick?: () => void;
  className?: string;
}

const colorMap: Record<string, string> = {
  green: 'bg-[#E3F6EA] text-[#0B7F54]',
  blue: 'bg-[#EAF0FD] text-[#1D4ED8]',
  orange: 'bg-[#FDF0DF] text-[#B45309]',
  purple: 'bg-[#F1E8FD] text-[#6D28D9]',
  pink: 'bg-[#FBE6E3] text-[#BE185D]',
  teal: 'bg-[#DDF3F0] text-[#0F766E]',
  amber: 'bg-[#FDF3E4] text-[#B45309]',
};

export function ModuleTile({
  icon,
  label,
  preview,
  badge,
  color = 'green',
  onClick,
  className,
}: ModuleTileProps) {
  return (
    <button
      onClick={onClick}
      className={cn(
        'relative flex flex-col items-center gap-2 rounded-card p-4 bg-surface shadow-card transition-all duration-move hover:shadow-pop',
        colorMap[color],
        className,
      )}
    >
      <div className={cn(
        'rounded-md p-2 bg-white/50 text-primary flex items-center justify-center',
        'w-10 h-10',
      )}>
        {icon}
      </div>
      <div className="text-card font-semibold text-center leading-tight">{label}</div>
      {preview && <div className="text-muted text-note text-center">{preview}</div>}
      {badge && (
        <div className="absolute -top-1 -right-1 bg-danger text-white text-[10px] font-semibold rounded-pill px-2 py-0.5">
          {badge}
        </div>
      )}
    </button>
  );
}
