/**
 * Autenticação: participantes entram só com o nome (login anônimo do Supabase)
 * e o administrador entra com senha. Papéis e permissões continuam no banco.
 */
import { CONFIG } from '../config/config.js';
import { supabase, run, toAppError, AppError, isConfigured } from './supabase.js';

export const ROLES = Object.freeze({ ADMIN: 'admin', PRESENTER: 'presenter', PARTICIPANT: 'participant' });
export const ROLE_LABEL = { admin: 'Administrador', presenter: 'Apresentador', participant: 'Participante' };


export function pageUrl(page, params) {
  const url = new URL(page, window.location.href);
  if (params) Object.entries(params).forEach(([k, v]) => v != null && url.searchParams.set(k, v));
  return url.toString();
}

export async function getSession() {
  if (!supabase) return null;
  const { data, error } = await supabase.auth.getSession();
  if (error) throw toAppError(error);
  return data.session;
}

/** Participante: entra só com o nome (conta anônima do Supabase Auth). */
export async function signInWithName(name) {
  const clean = String(name || '').trim().replace(/\s+/g, ' ');
  if (clean.length < 2) throw new AppError('Informe seu nome (pelo menos 2 letras).');
  if (clean.length > 40) throw new AppError('Use no máximo 40 caracteres no nome.');
  const { data, error } = await supabase.auth.signInAnonymously({ options: { data: { full_name: clean } } });
  if (error) throw toAppError(error);
  return data.session;
}

/** Administrador: e-mail fixo da configuração + senha digitada. A senha nunca fica no código. */
export async function signInAdmin(password) {
  if (!CONFIG.ADMIN_EMAIL) throw new AppError('Defina ADMIN_EMAIL em js/config/config.js.');
  if (!password) throw new AppError('Digite a senha do administrador.');
  const { data, error } = await supabase.auth.signInWithPassword({ email: CONFIG.ADMIN_EMAIL, password });
  if (error) {
    if (/invalid login credentials/i.test(error.message || '')) throw new AppError('Senha incorreta.');
    throw toAppError(error);
  }
  return data.session;
}

/** Conta anônima = entrou só com o nome; sair faz perder o acesso a esse histórico. */
export const isNameOnlyUser = (user) => Boolean(user?.is_anonymous);

export async function signOut() {
  try { sessionStorage.removeItem('cq-shell'); } catch { /* modo privado */ }
  try { await supabase?.auth.signOut(); } finally { window.location.replace(pageUrl('login.html')); }
}

export async function fetchMyProfile(userId) {
  return run(supabase.from('profiles').select('*').eq('id', userId).maybeSingle());
}

let cachedContext = null;

/**
 * Guarda de rota. Garante sessão válida, perfil ativo e papel permitido.
 * @param {{roles?: string[]}} opts
 * @returns {Promise<{session, user, profile}|null>} null quando redireciona
 */
export async function requireAuth({ roles } = {}) {
  if (!isConfigured) {
    window.location.replace(pageUrl('login.html'));
    return null;
  }
  if (cachedContext) return cachedContext;

  const session = await getSession();
  if (!session) {
    const next = window.location.pathname.split('/').pop() + window.location.search;
    window.location.replace(pageUrl('login.html', { next }));
    return null;
  }

  const profile = await fetchMyProfile(session.user.id);
  if (!profile || !profile.active) {
    await supabase.auth.signOut();
    window.location.replace(pageUrl('login.html', { reason: profile ? 'inactive' : 'noprofile' }));
    return null;
  }

  if (roles && !roles.includes(profile.role)) {
    window.location.replace(pageUrl('dashboard.html', { denied: 1 }));
    return null;
  }

  // Atualiza "visto por último" sem bloquear a página
  supabase.from('profiles').update({ last_seen_at: new Date().toISOString() }).eq('id', profile.id).then(() => {});

  // Sessão encerrada em outra aba → volta ao login
  supabase.auth.onAuthStateChange((event) => {
    if (event === 'SIGNED_OUT') window.location.replace(pageUrl('login.html'));
  });

  cachedContext = { session, user: session.user, profile };
  return cachedContext;
}

export const can = {
  createQuiz: (p) => p?.role === ROLES.ADMIN || p?.role === ROLES.PRESENTER,
  hostGame: (p) => p?.role === ROLES.ADMIN || p?.role === ROLES.PRESENTER,
  admin: (p) => p?.role === ROLES.ADMIN,
  editQuiz: (p, quiz) => p?.role === ROLES.ADMIN || (p?.role === ROLES.PRESENTER && quiz?.created_by === p.id),
};
