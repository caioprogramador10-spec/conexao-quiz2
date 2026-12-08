/**
 * Card de quiz reutilizado no dashboard, biblioteca e criação de sala.
 */
import { esc, safeUrl } from '../utils/dom.js';
import { plural, relative } from '../utils/format.js';
import { STATUS_LABEL } from '../services/quiz.service.js';
import { icon } from './icons.js';

const COVER_GRADS = [
  'linear-gradient(135deg,#2f5bff,#00ceb9)',
  'linear-gradient(135deg,#000c57,#00ceb9)',
  'linear-gradient(135deg,#1f8bff,#22c55e)',
  'linear-gradient(135deg,#f59e0b,#f43f5e)',
  'linear-gradient(135deg,#0891b2,#7c3aed)',
];

function gradFor(id = '') {
  let h = 0;
  for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return COVER_GRADS[h % COVER_GRADS.length];
}

export function coverHTML(quiz, cls = 'quiz-cover') {
  const url = quiz.cover_url ? safeUrl(quiz.cover_url) : '';
  return url
    ? `<div class="${cls}"><img src="${url}" alt="" loading="lazy"></div>`
    : `<div class="${cls}" style="background:${gradFor(quiz.id)}"><span class="cover-icon">${icon('sparkles', 34)}</span></div>`;
}

/**
 * @param {object} quiz
 * @param {{actions?: string, showStatus?: boolean}} opts  actions = HTML de botões
 */
export function quizCardHTML(quiz, { actions = '', showStatus = false } = {}) {
  return `
    <article class="card card-hover quiz-card" data-id="${esc(quiz.id)}">
      ${coverHTML(quiz)}
      <div class="quiz-card-body">
        <div class="row-between">
          <span class="badge">${icon('list', 12)} ${plural(quiz.question_count, 'pergunta', 'perguntas')}</span>
          ${showStatus ? `<span class="badge badge-${esc(quiz.status)}">${esc(STATUS_LABEL[quiz.status])}</span>` : ''}
        </div>
        <h3 class="quiz-card-title">${esc(quiz.title)}</h3>
        <p class="muted small quiz-card-desc">${esc(quiz.description || 'Sem descrição.')}</p>
        <span class="hint">Atualizado ${esc(relative(quiz.updated_at))}</span>
      </div>
      ${actions ? `<div class="quiz-card-actions">${actions}</div>` : ''}
    </article>`;
}
