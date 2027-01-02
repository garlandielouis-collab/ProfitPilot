'use client';

import { cn } from '../../lib/utils';

interface FeaturedCardProps {
  children: React.ReactNode;
  className?: string;
  gradient?: 'heroDark' | 'heroLight';
}

export function FeaturedCard({ children, className, gradient = 'heroDark' }: FeaturedCardProps) {
  const gradients = {
    heroDark:
      'bg-gradient-to-br from-[#0B2340] via-[#113937] to-[#1E6B45]',
    heroLight:
      'bg-gradient-to-br from-[#E3F6EA] via-[#D1F0E4] to-[#B4E4C7]',
  };

  return (
    <div
      className={cn(
        'relative rounded-panel p-6 text-white overflow-hidden shadow-featured-dark bg-hero-dark',
        gradients[gradient],
        className,
      )}
    >
      {children}
    </div>
  );
}

