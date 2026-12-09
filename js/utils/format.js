/**
 * Formatação pt-BR.
 */
const nf = new Intl.NumberFormat('pt-BR');
const df = new Intl.DateTimeFormat('pt-BR', { dateStyle: 'short', timeStyle: 'short' });
const dOnly = new Intl.DateTimeFormat('pt-BR', { dateStyle: 'medium' });
const rtf = new Intl.RelativeTimeFormat('pt-BR', { numeric: 'auto' });

export const num = (n) => nf.format(Number(n) || 0);
export const dateTime = (d) => (d ? df.format(new Date(d)) : '—');
export const date = (d) => (d ? dOnly.format(new Date(d)) : '—');
export const pct = (v) => `${(Number(v) || 0).toLocaleString('pt-BR', { maximumFractionDigits: 1 })}%`;
export const seconds = (ms) => `${((Number(ms) || 0) / 1000).toLocaleString('pt-BR', { maximumFractionDigits: 1 })}s`;

export function relative(d) {
  if (!d) return '—';
  const diff = (new Date(d).getTime() - Date.now()) / 1000;
  const abs = Math.abs(diff);
  if (abs < 60) return rtf.format(Math.round(diff), 'second');
  if (abs < 3600) return rtf.format(Math.round(diff / 60), 'minute');
  if (abs < 86400) return rtf.format(Math.round(diff / 3600), 'hour');
  if (abs < 86400 * 30) return rtf.format(Math.round(diff / 86400), 'day');
  return date(d);
}

export function initials(name) {
  const parts = String(name || '?').trim().split(/\s+/).filter(Boolean);
  return ((parts[0]?.[0] || '?') + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase();
}

export const plural = (n, one, many) => `${num(n)} ${Number(n) === 1 ? one : many}`;

export function greeting() {
  const h = new Date().getHours();
  return h < 12 ? 'Bom dia' : h < 18 ? 'Boa tarde' : 'Boa noite';
}

export const ACTIVITY_LABEL = {
  'user.signup': 'Criou a conta',
  'quiz.create': 'Criou um quiz',
  'quiz.update': 'Editou um quiz',
  'quiz.duplicate': 'Duplicou um quiz',
  'quiz.delete': 'Excluiu um quiz',
  'quiz.status.published': 'Publicou um quiz',
  'quiz.status.archived': 'Arquivou um quiz',
  'quiz.status.draft': 'Moveu um quiz para rascunho',
  'room.create': 'Criou uma sala',
  'room.start': 'Iniciou uma partida',
  'room.finish': 'Finalizou uma partida',
  'room.cancel': 'Cancelou uma sala',
  'room.join': 'Entrou em uma partida',
  'solo.start': 'Iniciou um desafio individual',
  'solo.finish': 'Concluiu um desafio individual',
  'admin.set_role': 'Alterou uma permissão',
  'admin.activate_user': 'Reativou um usuário',
  'admin.deactivate_user': 'Desativou um usuário',
  'admin.update_user': 'Editou um usuário',
  'admin.delete_user': 'Excluiu um usuário',
  'admin.delete_quiz': 'Excluiu um quiz (admin)',
  'admin.update_room': 'Editou uma partida',
  'admin.delete_room': 'Excluiu uma partida',
  'admin.update_score': 'Editou um resultado',
  'admin.delete_score': 'Excluiu um resultado',
};
