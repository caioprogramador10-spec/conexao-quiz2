/**
 * Partidas ao vivo: chamadas RPC (o servidor controla estado, tempo e pontos).
 */
import { supabase, rpc, run } from './supabase.js';

export const createRoom = (quizId) => rpc('create_room', { p_quiz_id: quizId });
export const joinRoom = (pin, displayName) => rpc('join_room', { p_pin: pin, p_display_name: displayName });
export const startGame = (roomId) => rpc('host_start_game', { p_room_id: roomId });
export const advance = (roomId, fromStatus) => rpc('host_advance', { p_room_id: roomId, p_from: fromStatus });
export const endGame = (roomId) => rpc('host_end_game', { p_room_id: roomId });
export const removeParticipant = (roomId, participantId) =>
  rpc('host_remove_participant', { p_room_id: roomId, p_participant_id: participantId });
export const submitAnswer = (roomId, alternativeId) =>
  rpc('submit_live_answer', { p_room_id: roomId, p_alternative_id: alternativeId });
export const getRoomState = (roomId) => rpc('get_room_state', { p_room_id: roomId });
export const getLeaderboard = (roomId, limit = 50) => rpc('get_room_leaderboard', { p_room_id: roomId, p_limit: limit });
export const getRoomReport = (roomId) => rpc('get_room_report', { p_room_id: roomId });

export async function listParticipants(roomId) {
  return run(supabase.from('participants').select('id, user_id, display_name, joined_at').eq('room_id', roomId).order('joined_at'));
}

/** Salas visíveis ao usuário (anfitrião, participante ou admin — via RLS) */
export async function listRooms({ hostId, limit = 50, status } = {}) {
  let q = supabase
    .from('rooms')
    .select('id, pin, quiz_id, quiz_title, host_id, status, total_questions, current_question_index, created_at, started_at, finished_at')
    .order('created_at', { ascending: false })
    .limit(limit);
  if (hostId) q = q.eq('host_id', hostId);
  if (status) q = q.in('status', Array.isArray(status) ? status : [status]);
  return run(q);
}

export const ROOM_STATUS_LABEL = {
  lobby: 'No lobby',
  question: 'Em andamento',
  reveal: 'Em andamento',
  leaderboard: 'Em andamento',
  finished: 'Finalizada',
  cancelled: 'Cancelada',
};
