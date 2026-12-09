/**
 * Rankings: geral, mensal, semanal e por quiz — com pódio dos 3 primeiros.
 */
import { bootPage, avatarHTML } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { podiumHTML } from '../components/podium.js';
import { getRanking } from '../services/ranking.service.js';
import { listQuizzes } from '../services/quiz.service.js';
import { esc, $, on, getParam } from '../utils/dom.js';
import { num, pct } from '../utils/format.js';
import { loadingBlock, emptyState, errorState } from '../utils/ui.js';


async function init({ main }) {
  const state = { period: 'all', quizId: getParam('quiz') || '' };
  if (state.quizId) state.period = 'quiz';

  main.innerHTML = `
    <div class="toolbar">
      <div class="tabs" role="tablist">
        <button class="tab" data-period="all">Geral</button>
        <button class="tab" data-period="month">Mensal</button>
        <button class="tab" data-period="week">Semanal</button>
        <button class="tab" data-period="quiz">Por quiz</button>
      </div>
      <select class="select" id="quiz-select" style="max-width:340px" hidden aria-label="Quiz"><option value="">Carregando quizzes...</option></select>
      <a class="btn btn-ghost" href="partidas.html">${icon('gamepad', 18)} Ranking por partida</a>
    </div>
    <div id="me-box"></div>
    <div id="board"></div>`;

  const select = $('#quiz-select');
  try {
    const quizzes = await listQuizzes({ status: 'published', limit: 200 });
    select.innerHTML = `<option value="">Selecione um quiz</option>${quizzes.map((q) =>
      `<option value="${esc(q.id)}" ${q.id === state.quizId ? 'selected' : ''}>${esc(q.title)}</option>`).join('')}`;
  } catch { select.innerHTML = '<option value="">Não foi possível carregar</option>'; }

  function syncTabs() {
    main.querySelectorAll('[data-period]').forEach((t) => t.classList.toggle('active', t.dataset.period === state.period));
    select.hidden = state.period !== 'quiz';
  }

  async function load() {
    syncTabs();
    const board = $('#board');
    if (state.period === 'quiz' && !state.quizId) {
      $('#me-box').innerHTML = '';
      board.innerHTML = emptyState({ iconName: 'library', title: 'Selecione um quiz', text: 'Veja quem mais pontuou em um quiz específico.' });
      return;
    }
    board.innerHTML = loadingBlock('Calculando ranking...');
    try {
      const rows = await getRanking({
        period: state.period === 'quiz' ? 'all' : state.period,
        quizId: state.period === 'quiz' ? state.quizId : null,
        limit: 100,
      });
      const me = rows.find((r) => r.is_me);
      $('#me-box').innerHTML = me ? `
        <div class="card me-rank mb-3">${avatarHTML({ display_name: me.display_name, avatar_url: me.avatar_url }, 48)}
          <div class="grow"><span class="muted small">Sua posição</span><div class="me-rank-pos">${me.position}º lugar</div></div>
          <div class="me-rank-stats"><div><strong>${num(me.points)}</strong><span>pontos</span></div>
          <div><strong>${num(me.games)}</strong><span>jogos</span></div><div><strong>${pct(me.accuracy)}</strong><span>acertos</span></div></div>
        </div>` : '';

      if (!rows.length) {
        board.innerHTML = emptyState({ iconName: 'trophy', title: 'Ranking vazio', text: 'Ainda não há partidas concluídas neste período.' });
        return;
      }
      board.innerHTML = `
        <div class="card podium-card">${podiumHTML(rows.slice(0, 3))}</div>
        <div class="table-wrap mt-3"><table class="table">
          <thead><tr><th>#</th><th>Funcionário</th><th class="num">Pontuação</th><th class="num">Jogos</th><th class="num">Taxa de acertos</th></tr></thead>
          <tbody>${rows.map((r) => `
            <tr class="${r.is_me ? 'is-me' : ''}">
              <td><span class="rank-pos rank-${r.position <= 3 ? r.position : 'n'}">${r.position}</span></td>
              <td><div class="row" style="gap:10px;flex-wrap:nowrap">${avatarHTML({ display_name: r.display_name, avatar_url: r.avatar_url }, 32)}<strong>${esc(r.display_name)}</strong>${r.is_me ? '<span class="badge badge-brand">Você</span>' : ''}</div></td>
              <td class="num"><strong>${num(r.points)}</strong></td>
              <td class="num">${num(r.games)}</td>
              <td class="num"><div class="acc-cell"><span class="acc-bar"><i style="width:${Math.min(100, r.accuracy)}%"></i></span>${pct(r.accuracy)}</div></td>
            </tr>`).join('')}</tbody></table></div>`;
    } catch (e) {
      board.innerHTML = errorState(e.message);
    }
  }

  on(main, 'click', '[data-period]', (e, el) => { state.period = el.dataset.period; load(); });
  on(main, 'click', '[data-action=retry]', load);
  select.addEventListener('change', () => { state.quizId = select.value; load(); });
  load();
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'ranking', title: 'Ranking' });
if (ctx) init(ctx);
