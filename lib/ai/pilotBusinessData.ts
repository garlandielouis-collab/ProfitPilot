// ═════════════════════════════════════════════════════════════════════════════
// PilotAI — point d'entrée serveur du contexte business.
//
// Ce fichier reste le seul à toucher à l'authentification (getBusinessContext,
// qui dépend des cookies Next). Toute la lecture/isolation/calcul vit dans
// `pilotDataBuild.buildPilotBusinessData`, un module pur testable sous Node.
//
// La route /api/ai/chat appelle `loadPilotBusinessData` ; les tests appellent
// directement le constructeur avec un contexte et un client Supabase fictifs.
// ═════════════════════════════════════════════════════════════════════════════

import { getBusinessContext } from '../serverAuth';
import {
  buildPilotBusinessData,
  PilotDataError,
  type PilotBusinessData,
} from './pilotDataBuild';

export { PilotDataError };
export type { PilotBusinessData };

export async function loadPilotBusinessData(
  question: string,
  now: Date = new Date(),
): Promise<PilotBusinessData> {
  const ctx = await getBusinessContext();
  return buildPilotBusinessData(ctx, question, now);
}
