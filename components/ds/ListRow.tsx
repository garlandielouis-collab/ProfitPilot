'use client';

import { cn } from '../../lib/utils';

interface ListRowProps {
  avatar?: React.ReactNode;
  title: string;
  subtitle?: string;
  value?: React.ReactNode;
  action?: React.ReactNode;
  className?: string;
  onClick?: () => void;
}

export function ListRow({
  avatar,
  title,
  subtitle,
  value,
  action,
  className,
  onClick,
}: ListRowProps) {
  return (
    <div
      onClick={onClick}
      className={cn(
        'flex items-center justify-between gap-3 px-4 py-3 border-b border-border',
        className,
      )}
    >
      <div className="flex items-center gap-3">
        {avatar && <div className="flex-shrink-0">{avatar}</div>}
        <div className="flex-1 min-w-0">
          <div className="text-card font-semibold leading-tight">{title}</div>
          {subtitle && <div className="text-muted text-note">{subtitle}</div>}
        </div>
      </div>
      {value && <div className="flex-shrink-0 text-right text-body">{value}</div>}
      {action && <div className="flex-shrink-0">{action}</div>}
    </div>
  );
}
