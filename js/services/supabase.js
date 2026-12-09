/**
 * Cliente Supabase único da aplicação + helpers de chamada com tratamento de erro.
 */
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { CONFIG } from '../config/config.js';

export const isConfigured =
  /^https:\/\/.+/.test(CONFIG.SUPABASE_URL) &&
  !CONFIG.SUPABASE_URL.includes('SEU-PROJETO') &&
  CONFIG.SUPABASE_ANON_KEY &&
  !CONFIG.SUPABASE_ANON_KEY.includes('SUA-CHAVE');

export const supabase = isConfigured
  ? createClient(CONFIG.SUPABASE_URL, CONFIG.SUPABASE_ANON_KEY, {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true,
      },
      realtime: { params: { eventsPerSecond: 20 } },
    })
  : null;

/** Erro de aplicação com mensagem amigável em português */
export class AppError extends Error {
  constructor(message, { code, cause } = {}) {
    super(message);
    this.name = 'AppError';
    this.code = code;
    this.cause = cause;
  }
}

const FRIENDLY = {
  'Failed to fetch': 'Sem conexão com o servidor. Verifique sua internet.',
  'JWT expired': 'Sua sessão expirou. Entre novamente.',
  'Database error saving new user': 'Não foi possível criar o acesso. Verifique o nome informado.',
  'Anonymous sign-ins are disabled': 'O acesso por nome está desligado no Supabase. Ligue "Allow anonymous sign-ins".',
  'Request rate limit reached': 'Muitas tentativas. Aguarde alguns minutos e tente novamente.',
  'Signups not allowed for otp': 'Cadastro desabilitado no Supabase. Habilite "Allow new users to sign up".',
  'Email rate limit exceeded': 'Muitas solicitações. Aguarde alguns minutos e tente novamente.',
  'Token has expired or is invalid': 'Código inválido ou expirado. Solicite um novo.',
};

/** Converte erros do Supabase/PostgREST em AppError com mensagem legível */
export function toAppError(error) {
  if (!error) return null;
  if (error instanceof AppError) return error;
  const raw = error.message || error.error_description || String(error);
  const key = Object.keys(FRIENDLY).find((k) => raw.includes(k));
  let message = key ? FRIENDLY[key] : raw;
  if (error.code === '42501' && !key && !/[À-ú]/.test(raw)) message = 'Você não tem permissão para esta ação.';
  if (error.code === 'PGRST301') message = 'Sua sessão expirou. Entre novamente.';
  return new AppError(message, { code: error.code, cause: error });
}

function assertClient() {
  if (!supabase) throw new AppError('Supabase não configurado. Edite js/config/config.js.');
}

/** Chama uma função RPC e devolve os dados ou lança AppError */
export async function rpc(fn, args = {}) {
  assertClient();
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw toAppError(error);
  return data;
}

/** Executa uma query do query builder e devolve os dados ou lança AppError */
export async function run(query) {
  assertClient();
  const { data, error, count } = await query;
  if (error) throw toAppError(error);
  return count !== undefined && count !== null ? { data, count } : data;
}
