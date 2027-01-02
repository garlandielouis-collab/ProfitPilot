'use client';

import { cn } from '../../lib/utils';

interface ProgressBarProps {
  value: number; // 0-100
  max?: number;
  color?: 'emerald' | 'lime' | 'danger';
  className?: string;
}

export function ProgressBar({
  value,
  max = 100,
  color = 'emerald',
  className,
}: ProgressBarProps) {
  const percent = Math.min(100, Math.max(0, (value / max) * 100));
  const colors = {
    emerald: 'bg-accent',
    lime: 'bg-lime-500',
    danger: 'bg-danger',
  };

  return (
    <div
      className={cn(
        'w-full h-[6px] rounded-pill bg-[#EDF1F4] overflow-hidden',
        className,
      )}
    >
      <div
        className={cn(
          'h-full transition-all duration-move',
          colors[color],
        )}
        style={{ width: `${percent}%` }}
      />
    </div>
  );
}
