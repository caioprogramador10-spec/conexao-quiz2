/**
 * Rankings e estatísticas (agregações feitas no banco).
 */
import { supabase, rpc, run } from './supabase.js';

export const getRanking = ({ period = 'all', quizId = null, limit = 50 } = {}) =>
  rpc('get_ranking', { p_period: period, p_quiz_id: quizId, p_limit: limit });

export const getMyStats = () => rpc('get_my_stats');

/** Histórico individual (RLS: somente as linhas do próprio usuário) */
export async function getMyHistory(userId, limit = 100) {
  return run(
    supabase
      .from('user_scores')
      .select('id, source, quiz_id, quiz_title, room_id, attempt_id, points, correct_count, question_count, final_position, counts_for_ranking, created_at')
      .eq('user_id', userId)
      .order('created_at', { ascending: false })
      .limit(limit),
  );
}

export async function getMyRecentActivity(userId, limit = 8) {
  return run(
    supabase
      .from('activity_logs')
      .select('id, action, metadata, created_at')
      .eq('user_id', userId)
      .order('created_at', { ascending: false })
      .limit(limit),
  );
}
