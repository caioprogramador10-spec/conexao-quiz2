/**
 * Quizzes: listagem (RLS), leitura para edição e escrita (somente via RPC).
 */
import { supabase, rpc, run } from './supabase.js';

export const TIME_OPTIONS = [5, 10, 15, 20, 30, 45, 60];
export const POINT_OPTIONS = [
  { value: 0, label: 'Sem pontos' },
  { value: 500, label: 'Meia (500)' },
  { value: 1000, label: 'Padrão (1000)' },
  { value: 2000, label: 'Dobro (2000)' },
];
export const QUESTION_TYPES = {
  multiple_choice: 'Múltipla escolha',
  true_false: 'Verdadeiro ou falso',
  image: 'Pergunta com imagem',
};
export const STATUS_LABEL = { draft: 'Rascunho', published: 'Publicado', archived: 'Arquivado' };

const LIST_COLUMNS = 'id, title, description, cover_url, status, question_count, created_by, created_at, updated_at, published_at, allow_review';

/**
 * Lista quizzes visíveis ao usuário (as policies RLS decidem o que aparece).
 * @param {{status?: string, search?: string, mine?: string, limit?: number}} filters
 */
export async function listQuizzes({ status, search, mine, limit = 60 } = {}) {
  let q = supabase.from('quizzes').select(LIST_COLUMNS).order('updated_at', { ascending: false }).limit(limit);
  if (status) q = q.eq('status', status);
  if (mine) q = q.eq('created_by', mine);
  if (search) q = q.ilike('title', `%${search.replace(/[%_]/g, '')}%`);
  return run(q);
}

export async function getQuiz(id) {
  return run(supabase.from('quizzes').select(LIST_COLUMNS).eq('id', id).maybeSingle());
}

export const getQuizForEditor = (id) => rpc('get_quiz_for_editor', { p_quiz_id: id });
export const saveQuiz = (payload) => rpc('save_quiz', { p_quiz: payload });
export const setQuizStatus = (id, status) => rpc('set_quiz_status', { p_quiz_id: id, p_status: status });
export const duplicateQuiz = (id) => rpc('duplicate_quiz', { p_quiz_id: id });
export const deleteQuiz = (id, keepScores = true) => rpc('delete_quiz', { p_quiz_id: id, p_keep_scores: keepScores });

export async function countPublished() {
  const { count } = await run(supabase.from('quizzes').select('id', { count: 'exact', head: true }).eq('status', 'published'));
  return count ?? 0;
}
