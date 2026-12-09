/**
 * Biblioteca de quizzes: busca, filtros e ações conforme o perfil.
 */
import { bootPage } from '../components/layout.js';
import { quizCardHTML } from '../components/quiz-card.js';
import { icon } from '../components/icons.js';
import { can, pageUrl } from '../services/auth.service.js';
import { listQuizzes, setQuizStatus, duplicateQuiz, deleteQuiz } from '../services/quiz.service.js';
import { confirmDeleteQuiz } from '../components/delete-quiz-dialog.js';
import { esc, $, on, debounce } from '../utils/dom.js';
import { emptyState, errorState, skeletonCards, toast, toastError, confirmDialog, withLoading } from '../utils/ui.js';


function init({ profile, main }) {
  const presenter = can.createQuiz(profile);
  const admin = can.admin(profile);
  const state = { tab: 'published', search: '' };

  main.innerHTML = `
    <div class="toolbar">
      <div class="tabs" role="tablist">
        <button class="tab active" data-tab="published" role="tab">Publicados</button>
        ${presenter ? '<button class="tab" data-tab="mine" role="tab">Meus quizzes</button>' : ''}
        ${admin ? '<button class="tab" data-tab="draft" role="tab">Rascunhos</button><button class="tab" data-tab="archived" role="tab">Arquivados</button>' : ''}
      </div>
      <div class="search-box">${icon('search', 18)}<input class="input" id="search" type="search" placeholder="Buscar por título..."></div>
      ${presenter ? `<a class="btn btn-primary" href="editor-quiz.html">${icon('plus', 18)} Novo quiz</a>` : ''}
    </div>
    <div id="list"></div>`;

  const list = $('#list');

  async function load() {
    list.innerHTML = skeletonCards(6);
    try {
      const filters = { search: state.search };
      if (state.tab === 'published') filters.status = 'published';
      if (state.tab === 'mine') filters.mine = profile.id;
      if (state.tab === 'draft') filters.status = 'draft';
      if (state.tab === 'archived') filters.status = 'archived';
      const quizzes = await listQuizzes(filters);

      if (!quizzes.length) {
        list.innerHTML = emptyState({
          iconName: 'library',
          title: state.search ? 'Nenhum quiz encontrado' : 'Nada por aqui ainda',
          text: state.search ? 'Tente outro termo de busca.' : (presenter ? 'Crie seu primeiro quiz para começar.' : 'Aguarde a publicação de novos quizzes.'),
          action: presenter && !state.search ? `<a class="btn btn-primary mt-2" href="editor-quiz.html">${icon('plus', 18)} Criar quiz</a>` : '',
        });
        return;
      }
      list.innerHTML = `<div class="grid-cards">${quizzes.map((q) => quizCardHTML(q, {
        showStatus: state.tab !== 'published',
        actions: actionsFor(q),
        coverEditHref: can.editQuiz(profile, q) ? `editor-quiz.html?id=${encodeURIComponent(q.id)}&capa=1` : '',
      })).join('')}</div>`;
    } catch (e) {
      list.innerHTML = errorState(e.message);
    }
  }

  function actionsFor(q) {
    const editable = can.editQuiz(profile, q);
    const btns = [];
    if (q.status === 'published') {
      btns.push(`<a class="btn btn-primary btn-sm" href="desafio.html?quiz=${esc(q.id)}">${icon('play', 16)} Jogar</a>`);
      if (presenter) btns.push(`<a class="btn btn-secondary btn-sm" href="criar-sala.html?quiz=${esc(q.id)}">${icon('zap', 16)} Ao vivo</a>`);
    }
    if (editable) btns.push(`<a class="icon-btn" title="Editar" aria-label="Editar" href="editor-quiz.html?id=${esc(q.id)}">${icon('edit', 18)}</a>`);
    if (presenter) btns.push(`<button class="icon-btn" title="Duplicar" aria-label="Duplicar" data-act="duplicate" data-id="${esc(q.id)}">${icon('copy', 18)}</button>`);
    if (editable && q.status !== 'published') btns.push(`<button class="icon-btn" title="Publicar" aria-label="Publicar" data-act="publish" data-id="${esc(q.id)}">${icon('upload', 18)}</button>`);
    if (editable && q.status !== 'archived') btns.push(`<button class="icon-btn" title="Arquivar" aria-label="Arquivar" data-act="archive" data-id="${esc(q.id)}">${icon('archive', 18)}</button>`);
    if (editable) btns.push(`<button class="icon-btn danger" title="Excluir" aria-label="Excluir" data-act="delete" data-id="${esc(q.id)}" data-title="${esc(q.title)}">${icon('trash', 18)}</button>`);
    return btns.join('');
  }

  on(main, 'click', '[data-tab]', (e, el) => {
    main.querySelectorAll('[data-tab]').forEach((t) => t.classList.toggle('active', t === el));
    state.tab = el.dataset.tab;
    load();
  });

  on(main, 'click', '[data-action=retry]', load);

  on(main, 'click', '[data-act]', (e, el) => {
    const id = el.dataset.id;
    const act = el.dataset.act;
    withLoading(el, async () => {
      try {
        if (act === 'duplicate') {
          const newId = await duplicateQuiz(id);
          toast('Quiz duplicado como rascunho.', 'success');
          window.location.href = pageUrl('editor-quiz.html', { id: newId });
        } else if (act === 'publish') {
          await setQuizStatus(id, 'published');
          toast('Quiz publicado!', 'success');
          load();
        } else if (act === 'archive') {
          if (!(await confirmDialog({ title: 'Arquivar quiz', message: 'O quiz deixará de aparecer na biblioteca. Os resultados continuam no histórico.', confirmText: 'Arquivar' }))) return;
          await setQuizStatus(id, 'archived');
          toast('Quiz arquivado.', 'success');
          load();
        } else if (act === 'delete') {
          const { ok, keepScores } = await confirmDeleteQuiz(el.dataset.title);
          if (!ok) return;
          await deleteQuiz(id, keepScores);
          toast('Quiz excluído.', 'success');
          load();
        }
      } catch (err) {
        toastError(err);
      }
    });
  });

  $('#search').addEventListener('input', debounce((e) => { state.search = e.target.value.trim(); load(); }, 350));
  load();
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'library', title: 'Biblioteca de quizzes' });
if (ctx) init(ctx);
