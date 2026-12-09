/**
 * Card de quiz reutilizado no dashboard, biblioteca e criação de sala.
 */
import { esc, safeUrl } from '../utils/dom.js';
import { plural, relative } from '../utils/format.js';
import { STATUS_LABEL } from '../services/quiz.service.js';
import { icon } from './icons.js';

/**
 * Capa do quiz: a imagem escolhida no editor ou, sem imagem, o azul-marinho
 * do guia com pontinhos. editHref (opcional) mostra o botão "Trocar capa".
 */
export function coverHTML(quiz, cls = 'quiz-cover', editHref = '') {
  const url = quiz.cover_url ? safeUrl(quiz.cover_url) : '';
  const edit = editHref
    ? `<a class="cover-edit" href="${esc(editHref)}" title="Trocar a imagem da capa">${icon('upload', 14)} ${url ? 'Trocar capa' : 'Colocar capa'}</a>`
    : '';
  return url
    ? `<div class="${cls}"><img src="${url}" alt="" loading="lazy">${edit}</div>`
    : `<div class="${cls} cover-vazia"><span class="cover-icon">${icon('sparkles', 34)}</span>${edit}</div>`;
}

/**
 * @param {object} quiz
 * @param {{actions?: string, showStatus?: boolean, coverEditHref?: string}} opts  actions = HTML de botões
 */
export function quizCardHTML(quiz, { actions = '', showStatus = false, coverEditHref = '' } = {}) {
  return `
    <article class="card card-hover quiz-card" data-id="${esc(quiz.id)}">
      ${coverHTML(quiz, 'quiz-cover', coverEditHref)}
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
