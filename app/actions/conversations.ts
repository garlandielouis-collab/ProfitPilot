'use server';

import { revalidatePath } from 'next/cache';
import { getBusinessContext } from '../../lib/serverAuth';

export type Conversation = {
  id: string;
  title: string | null;
  created_at: string;
  updated_at: string;
};

export type Message = {
  id: string;
  conversation_id: string;
  role: 'user' | 'assistant' | 'system';
  content: string;
  tokens_used: number | null;
  model: string | null;
  metadata: unknown;
  created_at: string;
};

async function conversationOwnedByActiveBusiness(conversationId: string) {
  const { userId, businessId, supabase, can } = await getBusinessContext();
  if (!can('ai:use')) throw new Error('Action non autorisée.');
  const { data, error } = await supabase
    .from('ai_conversations')
    .select('id')
    .eq('id', conversationId)
    .eq('user_id', userId)
    .eq('business_id', businessId)
    .is('deleted_at', null)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data) throw new Error('Conversation introuvable.');
  return { userId, businessId, supabase };
}

export async function listConversations(): Promise<Conversation[]> {
  const { userId, businessId, supabase, can } = await getBusinessContext();
  if (!can('ai:use')) throw new Error('Action non autorisée.');
  const { data, error } = await supabase
    .from('ai_conversations')
    .select('id, title, created_at, updated_at')
    .eq('user_id', userId)
    .eq('business_id', businessId)
    .is('deleted_at', null)
    .order('updated_at', { ascending: false })
    .limit(50);
  if (error) throw new Error(error.message);
  return (data ?? []) as Conversation[];
}

export async function createConversation(title = 'Nouvelle analyse'): Promise<Conversation> {
  const { userId, businessId, can, supabase } = await getBusinessContext();
  if (!can('ai:use')) throw new Error('Action non autorisée.');
  const cleanTitle = title.trim().slice(0, 120) || 'Nouvelle analyse';
  const { data, error } = await supabase
    .from('ai_conversations')
    .insert({ user_id: userId, business_id: businessId, title: cleanTitle })
    .select('id, title, created_at, updated_at')
    .single();
  if (error) throw new Error(error.message);

  revalidatePath('/ai-assistant');
  return data as Conversation;
}

export async function renameConversation(id: string, title: string): Promise<void> {
  const { userId, businessId, supabase, can } = await getBusinessContext();
  if (!can('ai:use')) throw new Error('Action non autorisée.');
  const cleanTitle = title.trim().slice(0, 120);
  if (!cleanTitle) throw new Error('Le titre est obligatoire.');
  const { error } = await supabase
    .from('ai_conversations')
    .update({ title: cleanTitle, updated_at: new Date().toISOString() })
    .eq('id', id)
    .eq('user_id', userId)
    .eq('business_id', businessId);
  if (error) throw new Error(error.message);
  revalidatePath('/ai-assistant');
}

export async function deleteConversation(id: string): Promise<void> {
  const { userId, businessId, supabase, can } = await getBusinessContext();
  if (!can('ai:use')) throw new Error('Action non autorisée.');
  const { error } = await supabase
    .from('ai_conversations')
    .update({ deleted_at: new Date().toISOString() })
    .eq('id', id)
    .eq('user_id', userId)
    .eq('business_id', businessId);
  if (error) throw new Error(error.message);
  revalidatePath('/ai-assistant');
}

export async function listMessages(conversationId: string): Promise<Message[]> {
  const { supabase } = await conversationOwnedByActiveBusiness(conversationId);
  const { data, error } = await supabase
    .from('ai_messages')
    .select('id, conversation_id, role, content, tokens_used, model, metadata, created_at')
    .eq('conversation_id', conversationId)
    .order('created_at', { ascending: false })
    .limit(200);
  if (error) throw new Error(error.message);
  return ((data ?? []) as Message[]).reverse();
}
