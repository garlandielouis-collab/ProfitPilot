'use client';

import { cn } from '../../lib/utils';

interface RoundButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: 'ghost' | 'outline' | 'solid';
  size?: 'sm' | 'md' | 'lg';
  icon?: React.ReactNode;
  label?: string;
}

export function RoundButton({
  variant = 'ghost',
  size = 'md',
  className,
  icon,
  label,
  ...props
}: RoundButtonProps) {
  const sizes = {
    sm: 'h-10 w-10',   // 40px — contrôle contextuel
    md: 'h-11 w-11',   // 44px — cible tactile minimale
    lg: 'h-12 w-12',   // 48px — action secondaire
  };

  const variants = {
    ghost: 'bg-white hover:bg-surface2 border border-transparent',
    outline: 'bg-white border border-border',
    solid: 'bg-primary text-white hover:bg-primary-h',
  };

  return (
    <button
      className={cn(
        'rounded-pill flex items-center justify-center transition-all duration-press',
        sizes[size],
        variants[variant],
        className,
      )}
      {...props}
    >
      {icon && <span className={cn('shrink-0', icon === 'text' ? '' : 'text-current')}>{icon}</span>}
      {label && <span className="ml-2 text-body font-semibold">{label}</span>}
    </button>
  );
}
