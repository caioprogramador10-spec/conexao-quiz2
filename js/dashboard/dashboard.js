/**
 * Dashboard: saudação, indicadores pessoais, ações rápidas, quizzes recentes,
 * partidas abertas e últimas atividades.
 */
import { bootPage, avatarHTML } from '../components/layout.js';
import { quizCardHTML } from '../components/quiz-card.js';
import { icon } from '../components/icons.js';
import { can, pageUrl } from '../services/auth.service.js';
import { listQuizzes } from '../services/quiz.service.js';
import { listRooms, ROOM_STATUS_LABEL } from '../services/game.service.js';
import { getMyStats, getMyRecentActivity } from '../services/ranking.service.js';
import { esc, getParam, $ } from '../utils/dom.js';
import { num, greeting, relative, pct, ACTIVITY_LABEL } from '../utils/format.js';
import { emptyState, errorState, toastError, skeletonCards } from '../utils/ui.js';

// Redirecionamento pós-login (?next=pagina.html)
const next = getParam('next');
const redirecting = !!next && /^[a-z0-9-]+\.html(\?[\w=&%-]*)?$/i.test(next) && next !== 'dashboard.html';
if (redirecting) {
  window.location.replace(pageUrl(next));
} else {
  const ctx = await bootPage({ active: 'dashboard', title: 'Início' });
  if (ctx) render(ctx);
}

function render({ profile, main }) {
  const isPresenter = can.hostGame(profile);
  main.innerHTML = `
    <section class="welcome card">
      <div class="welcome-left">
        ${avatarHTML(profile, 64)}
        <div>
          <p class="muted mb-0">${greeting()},</p>
          <h2 class="welcome-name">${esc(profile.display_name || profile.full_name)} 👋</h2>
          <p class="muted small">Pronto para mais um desafio?</p>
        </div>
      </div>
      <form class="pin-quick" id="pin-form" autocomplete="off">
        <label class="sr-only" for="pin">PIN da sala</label>
        <input id="pin" class="input pin-input" inputmode="numeric" maxlength="6" placeholder="PIN da sala" required>
        <button class="btn btn-primary" type="submit">${icon('door', 18)} Entrar</button>
      </form>
    </section>

    <section class="grid-4 mt-3" id="stats">
      ${['Quizzes disponíveis', 'Jogos realizados', 'Pontuação acumulada', 'Posição no ranking']
        .map((l, i) => `<div class="card stat-card"><div class="stat-icon bg-grad-${i + 1}">${icon(['library', 'gamepad', 'star', 'trophy'][i], 22)}</div>
          <div><div class="stat-value skeleton" style="width:60px;height:28px"></div><div class="stat-label">${l}</div></div></div>`).join('')}
    </section>

    <section class="quick-actions mt-3">
      ${isPresenter ? `
        <a class="action-tile card card-hover" href="criar-sala.html"><span class="stat-icon bg-grad-3">${icon('play', 22)}</span>
          <div><strong>Iniciar partida</strong><span class="muted small">Crie uma sala ao vivo com PIN</span></div></a>
        <a class="action-tile card card-hover" href="editor-quiz.html"><span class="stat-icon bg-grad-1">${icon('plus', 22)}</span>
          <div><strong>Criar quiz</strong><span class="muted small">Monte perguntas e alternativas</span></div></a>` : ''}
      <a class="action-tile card card-hover" href="biblioteca.html"><span class="stat-icon bg-grad-2">${icon('target', 22)}</span>
        <div><strong>Desafio individual</strong><span class="muted small">Jogue no seu ritmo</span></div></a>
      <a class="action-tile card card-hover" href="ranking.html"><span class="stat-icon bg-grad-4">${icon('trophy', 22)}</span>
        <div><strong>Ver ranking</strong><span class="muted small">Geral, mensal e semanal</span></div></a>
    </section>

    <section class="mt-4" id="open-rooms" hidden></section>

    <section class="dash-grid mt-4">
      <div>
        <div class="row-between"><h2 class="section-title">${icon('sparkles')} Quizzes recentes</h2>
          <a class="btn btn-ghost btn-sm" href="biblioteca.html">Ver todos ${icon('arrow-right', 16)}</a></div>
        <div id="recent-quizzes">${skeletonCards(3)}</div>
      </div>
      <aside>
        <h2 class="section-title">${icon('history')} Últimas atividades</h2>
        <div class="card" id="activity"><div class="skeleton sk-line"></div></div>
      </aside>
    </section>`;

  $('#pin-form').addEventListener('submit', (e) => {
    e.preventDefault();
    const pin = $('#pin').value.replace(/\D/g, '');
    if (pin.length !== 6) return toastError(new Error('O PIN tem 6 dígitos.'));
    window.location.href = pageUrl('entrar.html', { pin });
  });
  $('#pin').addEventListener('input', (e) => { e.target.value = e.target.value.replace(/\D/g, ''); });

  loadStats();
  loadRecent();
  loadActivity(profile);
  loadOpenRooms(profile);
}

async function loadStats() {
  const box = $('#stats');
  try {
    const s = await getMyStats();
    const values = [
      num(s.available_quizzes),
      num(s.games),
      num(s.points),
      s.rank_position ? `${s.rank_position}º` : '—',
    ];
    box.querySelectorAll('.stat-value').forEach((el, i) => {
      el.classList.remove('skeleton');
      el.removeAttribute('style');
      el.textContent = values[i];
    });
    const acc = s.questions > 0 ? (s.correct * 100) / s.questions : 0;
    box.querySelectorAll('.stat-label')[1].textContent = `Jogos realizados · ${pct(acc)} de acerto`;
  } catch (e) {
    toastError(e);
  }
}

async function loadRecent() {
  const box = $('#recent-quizzes');
  try {
    const quizzes = await listQuizzes({ status: 'published', limit: 6 });
    box.innerHTML = quizzes.length
      ? `<div class="grid-cards">${quizzes.map((q) => quizCardHTML(q, {
          actions: `<a class="btn btn-primary btn-sm" href="desafio.html?quiz=${esc(q.id)}">${icon('play', 16)} Jogar</a>`,
        })).join('')}</div>`
      : emptyState({ iconName: 'library', title: 'Nenhum quiz publicado ainda', text: 'Quando um quiz for publicado ele aparecerá aqui.' });
  } catch (e) {
    box.innerHTML = errorState(e.message);
    box.querySelector('[data-action=retry]').onclick = loadRecent;
  }
}

async function loadActivity(profile) {
  const box = $('#activity');
  try {
    const items = await getMyRecentActivity(profile.id, 8);
    box.innerHTML = items.length
      ? `<ul class="activity-list">${items.map((a) => `
          <li><span class="dot"></span><div><strong>${esc(ACTIVITY_LABEL[a.action] || a.action)}</strong>
          ${a.metadata?.title ? `<span class="muted small"> · ${esc(a.metadata.title)}</span>` : ''}
          <div class="hint">${esc(relative(a.created_at))}</div></div></li>`).join('')}</ul>`
      : `<p class="muted small">Nenhuma atividade ainda. Que tal jogar o primeiro quiz?</p>`;
  } catch (e) {
    box.innerHTML = `<p class="muted small">${esc(e.message)}</p>`;
  }
}

async function loadOpenRooms(profile) {
  const box = $('#open-rooms');
  try {
    const rooms = await listRooms({ status: ['lobby', 'question', 'reveal', 'leaderboard'], limit: 6 });
    if (!rooms.length) return;
    box.hidden = false;
    box.innerHTML = `
      <h2 class="section-title">${icon('zap')} Partidas abertas</h2>
      <div class="grid-cards">${rooms.map((r) => {
        const host = r.host_id === profile.id;
        return `<div class="card room-chip">
          <div class="row-between"><span class="badge badge-live">● ${esc(ROOM_STATUS_LABEL[r.status])}</span>
          <span class="mono">PIN ${esc(r.pin)}</span></div>
          <h3 class="mt-1">${esc(r.quiz_title)}</h3>
          <a class="btn ${host ? 'btn-primary' : 'btn-secondary'} btn-sm" href="${host ? 'apresentar' : 'jogar'}.html?room=${esc(r.id)}">
            ${host ? 'Voltar ao controle' : 'Voltar para a partida'} ${icon('arrow-right', 16)}</a>
        </div>`;
      }).join('')}</div>`;
  } catch (e) {
    console.warn(e);
  }
}
