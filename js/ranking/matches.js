/**
 * Partidas: lista de salas (as que criei, das quais participei ou todas, se
 * admin) e detalhe com ranking da partida e relatório por pergunta.
 */
import { bootPage } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { podiumHTML } from '../components/podium.js';
import { can, pageUrl } from '../services/auth.service.js';
import { listRooms, getLeaderboard, getRoomReport, getRoomState, ROOM_STATUS_LABEL } from '../services/game.service.js';
import { esc, $, on, getParam } from '../utils/dom.js';
import { num, pct, dateTime, seconds } from '../utils/format.js';
import { loadingBlock, emptyState, errorState } from '../utils/ui.js';

function statusBadge(s) {
  const cls = s === 'finished' ? 'badge-published' : s === 'cancelled' ? 'badge-archived' : 'badge-live';
  return `<span class="badge ${cls}">${esc(ROOM_STATUS_LABEL[s])}</span>`;
}

function list({ profile, main }) {
  const presenter = can.hostGame(profile);
  const admin = can.admin(profile);
  let tab = presenter ? 'mine' : 'joined';

  main.innerHTML = `
    <div class="toolbar">
      <div class="tabs">
        ${presenter ? '<button class="tab" data-tab="mine">Minhas salas</button>' : ''}
        <button class="tab" data-tab="joined">Participei</button>
        ${admin ? '<button class="tab" data-tab="all">Todas</button>' : ''}
      </div>
      <div class="grow"></div>
      <a class="btn btn-secondary" href="entrar.html">${icon('door', 18)} Entrar com PIN</a>
      ${presenter ? `<a class="btn btn-primary" href="criar-sala.html">${icon('play', 18)} Criar sala</a>` : ''}
    </div>
    <div id="rooms"></div>`;

  async function load() {
    main.querySelectorAll('[data-tab]').forEach((t) => t.classList.toggle('active', t.dataset.tab === tab));
    const box = $('#rooms');
    box.innerHTML = loadingBlock();
    try {
      let rooms = await listRooms({ hostId: tab === 'mine' ? profile.id : undefined, limit: 100 });
      if (tab === 'joined') rooms = rooms.filter((r) => r.host_id !== profile.id);
      if (!rooms.length) {
        box.innerHTML = emptyState({ iconName: 'gamepad', title: 'Nenhuma partida encontrada',
          text: tab === 'mine' ? 'Crie uma sala para jogar com sua equipe.' : 'Entre em uma partida com o PIN informado pelo apresentador.' });
        return;
      }
      box.innerHTML = `<div class="table-wrap"><table class="table">
        <thead><tr><th>Quiz</th><th>PIN</th><th>Status</th><th>Criada em</th><th class="num">Perguntas</th><th></th></tr></thead>
        <tbody>${rooms.map((r) => {
          const open = !['finished', 'cancelled'].includes(r.status);
          const host = r.host_id === profile.id;
          const href = open ? (host ? `apresentar.html?room=${esc(r.id)}` : `jogar.html?room=${esc(r.id)}`) : `partidas.html?room=${esc(r.id)}`;
          return `<tr><td><strong>${esc(r.quiz_title)}</strong></td><td class="mono">${esc(r.pin)}</td><td>${statusBadge(r.status)}</td>
            <td>${dateTime(r.created_at)}</td><td class="num">${r.total_questions}</td>
            <td><a class="btn ${open ? 'btn-primary' : 'btn-ghost'} btn-sm" href="${href}">${open ? 'Abrir' : 'Ver resultado'}</a></td></tr>`;
        }).join('')}</tbody></table></div>`;
    } catch (e) {
      box.innerHTML = errorState(e.message);
    }
  }

  on(main, 'click', '[data-tab]', (e, el) => { tab = el.dataset.tab; load(); });
  on(main, 'click', '[data-action=retry]', load);
  load();
}

async function detail({ profile, main }, roomId) {
  main.innerHTML = loadingBlock('Carregando partida...');
  try {
    const state = await getRoomState(roomId);
    const r = state.room;
    if (!['finished', 'cancelled'].includes(r.status)) {
      window.location.replace(pageUrl(state.is_host ? 'apresentar.html' : 'jogar.html', { room: roomId }));
      return;
    }
    const rows = await getLeaderboard(roomId, 500);
    let report = null;
    if (state.is_host) report = await getRoomReport(roomId).catch(() => null);
    const me = rows.find((x) => x.is_me);

    main.innerHTML = `
      <a class="btn btn-ghost btn-sm mb-2" href="partidas.html">${icon('chevron-left', 16)} Partidas</a>
      <div class="card row-between mb-3">
        <div><h2>${esc(r.quiz_title)}</h2><p class="muted mb-0">PIN ${esc(r.pin)} · ${dateTime(r.created_at)} · ${rows.length} participante(s)</p></div>
        ${statusBadge(r.status)}
      </div>
      ${me ? `<div class="card me-rank mb-3"><div class="grow"><span class="muted small">Sua colocação</span>
        <div class="me-rank-pos">${me.position}º lugar</div></div><div class="me-rank-stats">
        <div><strong>${num(me.score)}</strong><span>pontos</span></div><div><strong>${me.correct_count}</strong><span>acertos</span></div></div></div>` : ''}
      ${rows.length ? `<div class="card podium-card">${podiumHTML(rows.slice(0, 3).map((x) => ({ ...x, points: x.score })))}</div>
        <div class="table-wrap mt-3"><table class="table"><thead><tr><th>#</th><th>Participante</th><th class="num">Pontos</th><th class="num">Acertos</th></tr></thead>
        <tbody>${rows.map((x) => `<tr class="${x.is_me ? 'is-me' : ''}"><td>${x.position}</td><td><strong>${esc(x.display_name)}</strong></td>
          <td class="num">${num(x.score)}</td><td class="num">${x.correct_count}/${Math.max(r.current_question_index + 1, 0)}</td></tr>`).join('')}</tbody></table></div>`
        : emptyState({ iconName: 'users', title: 'Ninguém participou desta sala' })}
      ${report ? `<h2 class="section-title mt-4">${icon('chart')} Relatório por pergunta</h2>
        <div class="table-wrap"><table class="table"><thead><tr><th>#</th><th>Pergunta</th><th class="num">Respostas</th><th class="num">Acertos</th><th class="num">Tempo médio</th></tr></thead>
        <tbody>${report.questions.map((q) => `<tr><td>${q.position + 1}</td><td style="white-space:normal">${esc(q.prompt)}</td>
          <td class="num">${q.answers}</td><td class="num">${pct(q.answers ? (q.correct * 100) / q.answers : 0)}</td>
          <td class="num">${q.avg_ms != null ? seconds(q.avg_ms) : '—'}</td></tr>`).join('')}</tbody></table></div>` : ''}`;
  } catch (e) {
    main.innerHTML = errorState(e.message);
    main.querySelector('[data-action=retry]').onclick = () => detail({ profile, main }, roomId);
  }
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'matches', title: 'Partidas' });
if (ctx) {
  const roomId = getParam('room');
  if (roomId) detail(ctx, roomId); else list(ctx);
}
