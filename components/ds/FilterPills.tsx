'use client';

import { cn } from '../../lib/utils';

interface FilterPillProps {
  value: string;
  label: string;
  active: boolean;
  onClick: () => void;
}

export function FilterPill({ value, label, active, onClick }: FilterPillProps) {
  return (
    <button
      onClick={onClick}
      className={cn(
        'relative flex items-center justify-center whitespace-nowrap',
        'rounded-pill px-3 py-1.5 text-note',
        active
          ? 'bg-primary text-white shadow-card'
          : 'bg-surface border border-border text-text2 hover:text-text hover:bg-surface2',
      )}
    >
      {label}
    </button>
  );
}

interface FilterPillsProps {
  items: { value: string; label: string }[];
  value: string;
  onChange: (value: string) => void;
}

export function FilterPills({ items, value, onChange }: FilterPillsProps) {
  return (
    <div className="flex flex-wrap gap-2">
      {items.map((item) => (
        <FilterPill
          key={item.value}
          value={item.value}
          label={item.label}
          active={item.value === value}
          onClick={() => onChange(item.value)}
        />
      ))}
    </div>
  );
}
