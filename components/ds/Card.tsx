'use client';

import { cn } from '../../lib/utils';

interface CardProps {
  children: React.ReactNode;
  className?: string;
  padding?: 'sm' | 'md' | 'lg';
  asChild?: boolean;
}

export function Card({ children, className, padding = 'md', asChild = false }: CardProps) {
  const paddingMap = {
    sm: 'p-4',
    md: 'p-6',   // 24px — marge intérieure carte (bible §2)
    lg: 'p-8',
  };

  return (
    <div
      className={cn(
        'relative rounded-card bg-surface border border-border shadow-card',
        paddingMap[padding],
        className,
      )}
    >
      {children}
    </div>
  );
}
