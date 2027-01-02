'use client';

import { cn } from '../../lib/utils';

interface SegmentedTabsProps {
  items: { value: string; label: string }[];
  value: string;
  onChange: (value: string) => void;
  className?: string;
  size?: 'sm' | 'md';
}

export function SegmentedTabs({
  items,
  value,
  onChange,
  className,
  size = 'md',
}: SegmentedTabsProps) {
  const height = size === 'sm' ? 'h-10' : 'h-12'; // 38-42px mobile, 48px desktop (bible §2)

  return (
    <div
      className={cn(
        'flex w-full items-center justify-center gap-1 rounded-lg bg-[#EAF1F8] p-1',
        className,
      )}
    >
      {items.map((item) => {
        const active = item.value === value;
        return (
          <button
            key={item.value}
            onClick={() => onChange(item.value)}
            className={cn(
              'relative flex items-center justify-center whitespace-nowrap',
              height,
              'rounded-control transition-all duration-move',
              active
                ? 'bg-primary text-white shadow-card'
                : 'text-text2 hover:text-text hover:bg-surface',
            )}
          >
            {item.label}
          </button>
        );
      })}
    </div>
  );
}
