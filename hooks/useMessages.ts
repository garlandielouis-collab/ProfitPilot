'use client';

import { useCallback, useRef } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';
import { QK } from '../lib/queryKeys';
import { listMessages, type Message } from '../app/actions/conversations';
import { normalizePilotMeta, type PilotMessageMeta } from '../lib/pilotMessage';

export type UIMessage = {
  id:        string;
  role:      'user' | 'assistant';
  content:   string;
  streaming?: boolean;
  /** Période/devise/indicateurs calculés, uniquement pour les réponses passées. */
  meta?:     PilotMessageMeta;
};

export function useMessages(conversationId: string | null) {
  const qc       = useQueryClient();
  const key      = QK.messages(conversationId ?? '');
  const abortRef = useRef<AbortController | null>(null);

  const query = useQuery({
    queryKey:  key,
    queryFn:   () => listMessages(conversationId!),
    enabled:   !!conversationId,
    staleTime: 0,
    select: (data): UIMessage[] =>
      data
        .filter((m): m is Message & { role: 'user' | 'assistant' } =>
          m.role === 'user' || m.role === 'assistant')
        .map((m) => ({
          id: m.id,
          role: m.role,
          content: m.content,
          meta: normalizePilotMeta(m.metadata),
        })),
  });

  const addOptimistic = useCallback(
    (msg: UIMessage) => { qc.setQueryData<UIMessage[]>(key, (old = []) => [...old, msg]); },
    [qc, key],
  );

  const patchLast = useCallback(
    (patch: Partial<UIMessage>) => {
      qc.setQueryData<UIMessage[]>(key, (old = []) => {
        if (!old.length) return old;
        const updated = [...old];
        updated[updated.length - 1] = { ...updated[updated.length - 1], ...patch };
        return updated;
      });
    },
    [qc, key],
  );

  const send = useMutation({
    mutationFn: async ({ text }: { text: string }) => {
      if (!conversationId) throw new Error('Aucune conversation sélectionnée');

      abortRef.current?.abort();
      const ctrl = new AbortController();
      abortRef.current = ctrl;

      addOptimistic({ id: `opt-user-${Date.now()}`, role: 'user', content: text });
      addOptimistic({ id: `opt-assistant-${Date.now()}`, role: 'assistant', content: '', streaming: true });

      const res = await fetch('/api/ai/chat', {
        method:  'POST',
        headers: { 'Content-Type': 'application/json' },
        body:    JSON.stringify({ userMessage: text, conversationId, stream: true }),
        signal:  ctrl.signal,
      });

      if (!res.ok) {
        // 403 (offre) et 429 (quota épuisé) portent dans `error` une phrase écrite
        // pour le marchand : elle dit comment continuer, « Erreur de connexion » non.
        // Les autres statuts restent techniques et gardent le message générique.
        const payload = await res.json().catch(() => null) as { error?: string } | null;
        if (payload?.error && [400, 403, 404, 429, 502, 503].includes(res.status)) {
          const refusal = new Error(payload.error);
          refusal.name = 'PilotAIRefusal';
          throw refusal;
        }
        throw new Error(`API ${res.status}`);
      }

      let fullContent = '';
      const reader  = res.body!.getReader();
      const decoder = new TextDecoder();
      // Un paquet réseau ne coïncide pas avec une ligne SSE : la dernière ligne
      // peut arriver coupée. On la garde jusqu'au paquet suivant, sinon ses mots
      // disparaissent ; à la fin du flux, le reste est traité tel quel.
      let buffer = '';

      while (true) {
        const { done, value } = await reader.read();
        buffer += done ? decoder.decode() : decoder.decode(value, { stream: true });
        const lines = buffer.split('\n');
        buffer = done ? '' : (lines.pop() ?? '');
        for (const line of lines) {
          if (!line.startsWith('data: ')) continue;
          const raw = line.slice(6);
          if (raw === '[DONE]') break;
          let parsed: { delta?: string; error?: string } | null = null;
          try {
            parsed = JSON.parse(raw);
          } catch {
            continue;
          }
          if (!parsed) continue;
          if (parsed.error) {
            const error = new Error(parsed.error);
            error.name = 'PilotAIRefusal';
            throw error;
          }
          fullContent += parsed.delta ?? '';
          patchLast({ content: fullContent });
        }
        if (done) break;
      }

      patchLast({ streaming: false });
      qc.invalidateQueries({ queryKey: key });
      return fullContent;
    },
    onError: (err: Error) => {
      if (err.name === 'AbortError') return;
      if (err.name === 'PilotAIRefusal') {
        patchLast({ content: `⚠️ ${err.message}`, streaming: false });
        toast.error(err.message);
        return;
      }
      patchLast({ content: '⚠️ Erreur de connexion. Réessayez.', streaming: false });
      toast.error('Erreur PilotAI');
    },
  });

  const cancel = useCallback(() => { abortRef.current?.abort(); }, []);

  return { query, send, cancel };
}
