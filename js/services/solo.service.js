/**
 * Modo individual: tempo e pontuação calculados no servidor.
 */
import { supabase, rpc, run } from './supabase.js';

export const startAttempt = (quizId) => rpc('solo_start_attempt', { p_quiz_id: quizId });
export const getQuestion = (attemptId) => rpc('solo_get_question', { p_attempt_id: attemptId });
export const submitAnswer = (attemptId, alternativeId) =>
  rpc('solo_submit_answer', { p_attempt_id: attemptId, p_alternative_id: alternativeId });
export const getResult = (attemptId) => rpc('solo_get_result', { p_attempt_id: attemptId });

export async function listMyAttempts(userId, limit = 50) {
  return run(
    supabase
      .from('quiz_attempts')
      .select('id, quiz_id, quiz_title, status, score, correct_count, total_questions, started_at, finished_at')
      .eq('user_id', userId)
      .order('started_at', { ascending: false })
      .limit(limit),
  );
}
