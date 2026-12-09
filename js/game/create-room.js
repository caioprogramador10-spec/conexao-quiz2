/**
 * Criar sala: o apresentador escolhe um quiz publicado e o servidor gera o PIN.
 */
import { bootPage } from '../components/layout.js';
import { quizCardHTML } from '../components/quiz-card.js';
import { icon } from '../components/icons.js';
import { pageUrl } from '../services/auth.service.js';
import { listQuizzes, getQuiz } from '../services/quiz.service.js';
import { createRoom, listRooms } from '../services/game.service.js';
import { esc, $, on, debounce, getParam } from '../utils/dom.js';
import { plural, relative } from '../utils/format.js';
import { emptyState, errorState, skeletonCards, toastError, withLoading } from '../utils/ui.js';


function init({ profile, main }) {
  main.innerHTML = `
    <div id="open-mine"></div>
    <div id="selected"></div>
    <h2 class="section-title mt-2">${icon('library')} Escolha um quiz publicado</h2>
    <div class="toolbar"><div class="search-box">${icon('search', 18)}<input class="input" id="search" type="search" placeholder="Buscar quiz..."></div></div>
    <div id="list"></div>`;

  let search = '';

  async function loadOpen() {
    try {
      const rooms = await listRooms({ hostId: profile.id, status: ['lobby', 'question', 'reveal', 'leaderboard'], limit: 5 });
      $('#open-mine').innerHTML = rooms.length ? `
        <div class="card mb-3"><div class="card-title">${icon('zap')} Suas salas abertas</div>
          <div class="stack">${rooms.map((r) => `
            <div class="row-between"><div><strong>${esc(r.quiz_title)}</strong>
              <div class="hint">PIN ${esc(r.pin)} · criada ${esc(relative(r.created_at))}</div></div>
              <a class="btn btn-secondary btn-sm" href="apresentar.html?room=${esc(r.id)}">Abrir controle ${icon('arrow-right', 16)}</a></div>`).join('')}
          </div></div>` : '';
    } catch (e) { console.warn(e); }
  }

  async function load() {
    const list = $('#list');
    list.innerHTML = skeletonCards(6);
    try {
      const quizzes = (await listQuizzes({ status: 'published', search })).filter((q) => q.question_count > 0);
      list.innerHTML = quizzes.length
        ? `<div class="grid-cards">${quizzes.map((q) => quizCardHTML(q, {
            actions: `<button class="btn btn-primary btn-sm" data-create="${esc(q.id)}" data-loading-text="Criando sala...">${icon('play', 16)} Criar sala</button>`,
          })).join('')}</div>`
        : emptyState({ iconName: 'library', title: 'Nenhum quiz publicado', text: 'Publique um quiz para iniciar uma partida.',
            action: `<a class="btn btn-primary mt-2" href="editor-quiz.html">${icon('plus', 18)} Criar quiz</a>` });
    } catch (e) {
      list.innerHTML = errorState(e.message);
    }
  }

  async function showPreselected(id) {
    try {
      const q = await getQuiz(id);
      if (!q || q.status !== 'published') return;
      $('#selected').innerHTML = `
        <div class="card selected-quiz mb-3">
          <div><span class="badge badge-brand">Quiz selecionado</span><h2 class="mt-1">${esc(q.title)}</h2>
            <p class="muted">${plural(q.question_count, 'pergunta', 'perguntas')}</p></div>
          <button class="btn btn-primary btn-lg" data-create="${esc(q.id)}" data-loading-text="Criando sala...">${icon('play', 20)} Criar sala com PIN</button>
        </div>`;
    } catch (e) { console.warn(e); }
  }

  on(main, 'click', '[data-create]', (e, el) => {
    withLoading(el, async () => {
      try {
        const room = await createRoom(el.dataset.create);
        window.location.href = pageUrl('apresentar.html', { room: room.id });
      } catch (err) {
        toastError(err);
      }
    });
  });
  on(main, 'click', '[data-action=retry]', load);
  $('#search').addEventListener('input', debounce((e) => { search = e.target.value.trim(); load(); }, 350));

  const pre = getParam('quiz');
  if (pre) showPreselected(pre);
  loadOpen();
  load();
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'matches', title: 'Criar sala ao vivo', roles: ['admin', 'presenter'] });
if (ctx) init(ctx);
