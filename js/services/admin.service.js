/**
 * Administração. Todas as operações são revalidadas no banco (RLS + RPCs).
 */
import { supabase, rpc, run } from './supabase.js';

export const getOverview = () => rpc('admin_get_overview');
export const setUserRole = (userId, role) => rpc('admin_set_user_role', { p_user_id: userId, p_role: role });
export const setUserActive = (userId, active) => rpc('admin_set_user_active', { p_user_id: userId, p_active: active });

export async function listUsers({ search, role, limit = 200 } = {}) {
  let q = supabase
    .from('profiles')
    .select('id, email, full_name, display_name, avatar_url, role, active, created_at, last_seen_at')
    .order('created_at', { ascending: false })
    .limit(limit);
  if (role) q = q.eq('role', role);
  if (search) {
    const s = search.replace(/[%_,()]/g, '');
    q = q.or(`email.ilike.%${s}%,full_name.ilike.%${s}%,display_name.ilike.%${s}%`);
  }
  return run(q);
}

export const listDomains = () => run(supabase.from('allowed_email_domains').select('*').order('created_at'));
export const addDomain = (domain, userId) =>
  run(supabase.from('allowed_email_domains').insert({ domain: domain.trim().toLowerCase(), created_by: userId }).select().single());
export const setDomainActive = (id, active) =>
  run(supabase.from('allowed_email_domains').update({ active }).eq('id', id));
export const deleteDomain = (id) => run(supabase.from('allowed_email_domains').delete().eq('id', id));

export const listSettings = () => run(supabase.from('app_settings').select('*'));
export const saveSetting = (key, value, userId) =>
  run(supabase.from('app_settings').upsert({ key, value, updated_by: userId, updated_at: new Date().toISOString() }));

export async function listResults(limit = 100) {
  return run(
    supabase
      .from('user_scores')
      .select('id, user_id, source, quiz_title, points, correct_count, question_count, final_position, created_at, profiles(display_name, email)')
      .order('created_at', { ascending: false })
      .limit(limit),
  );
}

export async function listLogs(limit = 100) {
  return run(
    supabase.from('activity_logs').select('id, user_id, action, entity_type, metadata, created_at, profiles(display_name, email)')
      .order('created_at', { ascending: false }).limit(limit),
  );
}

/* ---------- Editar / excluir (cada RPC revalida is_admin() no banco) ---------- */
export const updateUser = (userId, { displayName, role, active }) =>
  rpc('admin_update_user', { p_user_id: userId, p_display_name: displayName, p_role: role, p_active: active });
export const deleteUser = (userId) => rpc('admin_delete_user', { p_user_id: userId });
export const deleteQuizAdmin = (quizId) => rpc('admin_delete_quiz', { p_quiz_id: quizId });
export const updateRoom = (roomId, title) => rpc('admin_update_room', { p_room_id: roomId, p_title: title });
export const deleteRoom = (roomId) => rpc('admin_delete_room', { p_room_id: roomId });
export const updateScore = (scoreId, points, correct) =>
  rpc('admin_update_score', { p_score_id: scoreId, p_points: points, p_correct: correct });
export const deleteScore = (scoreId) => rpc('admin_delete_score', { p_score_id: scoreId });
export const updateDomain = (id, domain) =>
  run(supabase.from('allowed_email_domains').update({ domain: domain.trim().toLowerCase() }).eq('id', id));
