/**
 * Tela do APRESENTADOR (projetada/compartilhada na reunião).
 * Estados: lobby → pergunta → resultado da pergunta → placar → ... → pódio.
 * Todo avanço é feito por RPC idempotente (host_advance com estado esperado).
 */
import { bootFullscreen, brandHTML } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { podiumHTML } from '../components/podium.js';
import { pageUrl } from '../services/auth.service.js';
import { RoomSync } from '../services/realtime.service.js';
import { startGame, advance, endGame, getLeaderboard, listParticipants, removeParticipant } from '../services/game.service.js';
import { esc, $, on, getParam } from '../utils/dom.js';
import { num, plural } from '../utils/format.js';
import { toast, toastError, confirmDialog, loadingBlock, withLoading, openModal } from '../utils/ui.js';
import { qrSvg } from '../utils/qrcode.js';
import {
  timerHTML, updateTimer, answersHTML, questionImageHTML, leaderboardHTML, setConnectionBanner, confetti,
} from './game-ui.js';

const roomId = getParam('room');

function init() {
  const app = document.getElementById('app');
  if (!roomId) { window.location.replace(pageUrl('criar-sala.html')); return; }

  app.className = 'game-screen host-screen';
  app.innerHTML = `
    <header class="game-top">
      ${brandHTML()}
      <div class="game-top-info" id="top-info"></div>
      <div class="row">
        <button class="icon-btn" data-act="fullscreen" title="Tela cheia" aria-label="Tela cheia">${icon('eye', 18)}</button>
        <button class="btn btn-ghost btn-sm" data-act="end">${icon('flag', 16)} Encerrar</button>
      </div>
    </header>
    <main class="stage" id="stage">${loadingBlock('Conectando à sala...')}</main>`;

  const stage = $('#stage');
  let state = null;
  let lastKey = '';
  let autoAdvanced = '';
  let busy = false;
  let presenceIds = new Set();
  let tick = null;

  const sync = new RoomSync(roomId, {
    onState: handleState,
    onError: (e) => {
      if (/não participa|não encontrada/i.test(e.message)) {
        stage.innerHTML = `<div class="stage-center"><h2>${esc(e.message)}</h2><a class="btn btn-primary" href="criar-sala.html">Voltar</a></div>`;
        sync.destroy();
      } else console.warn(e);
    },
    onConnection: setConnectionBanner,
    onPresence: (ps) => {
      presenceIds = new Set(Object.keys(ps));
      document.querySelectorAll('[data-user]').forEach((el) => el.classList.toggle('online', presenceIds.has(el.dataset.user)));
    },
  });
  sync.start();
  window.addEventListener('beforeunload', () => sync.destroy());

  function handleState(s) {
    if (!s.is_host) { window.location.replace(pageUrl('jogar.html', { room: roomId })); return; }
    state = s;
    const r = s.room;
    $('#top-info').innerHTML = `<strong>${esc(r.quiz_title)}</strong>
      <span class="badge badge-brand">PIN ${esc(r.pin)}</span>
      ${r.current_question_index >= 0 && !['finished', 'cancelled'].includes(r.status)
        ? `<span class="muted small">Pergunta ${r.current_question_index + 1}/${r.total_questions}</span>` : ''}`;

    const key = `${r.status}:${r.current_question_index}`;
    if (key !== lastKey) {
      lastKey = key;
      renderStage();
    } else {
      updateLive();
    }
  }

  /* ------------------------------ Renderização ------------------------------ */
  function renderStage() {
    clearInterval(tick);
    const r = state.room;
    switch (r.status) {
      case 'lobby': return renderLobby();
      case 'question': return renderQuestion();
      case 'reveal': return renderReveal();
      case 'leaderboard': return renderLeaderboard();
      case 'finished': return renderFinished();
      case 'cancelled':
        stage.innerHTML = `<div class="stage-center"><h2>Sala cancelada</h2>
          <a class="btn btn-primary" href="criar-sala.html">Criar nova sala</a></div>`;
        return sync.destroy();
      default: return null;
    }
  }

  async function renderLobby() {
    const joinUrl = pageUrl('entrar.html');
    const qrUrl = pageUrl('entrar.html', { pin: state.room.pin });
    stage.innerHTML = `
      <div class="lobby">
        <div class="pin-panel pin-panel-qr">
          <button class="qr-box" data-act="qr-zoom" title="Ampliar QR Code" aria-label="Ampliar QR Code">${qrSvg(qrUrl, { label: 'QR Code para entrar na sala' })}</button>
          <div class="pin-info">
            <p class="muted">Aponte a câmera do celular para o QR Code<br>ou acesse <strong>${esc(joinUrl.replace(/^https?:\/\//, ''))}</strong> e digite o PIN</p>
            <div class="pin-display" aria-label="PIN">${esc(state.room.pin.slice(0, 3))}<span> </span>${esc(state.room.pin.slice(3))}</div>
            <button class="btn btn-ghost btn-sm" data-act="copy-pin">${icon('copy', 16)} Copiar convite</button>
          </div>
        </div>
        <div class="lobby-bar">
          <span class="lobby-count">${icon('users', 22)} <strong id="p-count">${num(state.participant_count)}</strong> participante(s)</span>
          <button class="btn btn-primary btn-lg" data-act="start" ${state.participant_count ? '' : 'disabled'} data-loading-text="Iniciando...">${icon('play', 20)} Iniciar partida</button>
        </div>
        <div class="lobby-players" id="players"><p class="muted center waiting-dots">Aguardando participantes</p></div>
      </div>`;
    await refreshPlayers();
  }

  async function refreshPlayers() {
    const box = $('#players');
    if (!box) return;
    try {
      const players = await listParticipants(roomId);
      box.innerHTML = players.length
        ? players.map((p) => `<span class="player-chip ${presenceIds.has(p.user_id) ? 'online' : ''}" data-user="${esc(p.user_id)}">
            <span class="presence-dot" title="Conectado"></span>${esc(p.display_name)}
            <button class="chip-x" data-act="kick" data-id="${esc(p.id)}" aria-label="Remover ${esc(p.display_name)}">${icon('x', 12)}</button></span>`).join('')
        : '<p class="muted center waiting-dots">Aguardando participantes</p>';
    } catch (e) { console.warn(e); }
  }

  function renderQuestion() {
    const q = state.question;
    stage.innerHTML = `
      <div class="q-stage">
        <div class="q-head"><h1 class="q-title">${esc(q.prompt)}</h1></div>
        <div class="q-middle">
          ${timerHTML(q.time_limit)}
          ${questionImageHTML(q) || `<div class="q-image placeholder-art">${icon('sparkles', 64)}</div>`}
          <div class="answer-counter"><strong id="a-count">${num(state.answer_count)}</strong><span>respostas</span></div>
        </div>
        ${answersHTML(q.alternatives)}
        <div class="stage-actions"><button class="btn btn-secondary" data-act="advance" data-from="question">${icon('chevron-right', 18)} Encerrar pergunta</button></div>
        <div class="get-ready" id="get-ready"><span>Prepare-se!</span><strong id="ready-count">3</strong></div>
      </div>`;
    startTick();
  }

  function startTick() {
    const q = state.question;
    const started = new Date(state.room.question_started_at).getTime();
    const ends = new Date(state.room.question_ends_at).getTime();
    const idx = state.room.current_question_index;
    const loop = () => {
      const now = sync.now();
      const ready = $('#get-ready');
      if (now < started) {
        ready?.classList.add('show');
        if ($('#ready-count')) $('#ready-count').textContent = Math.ceil((started - now) / 1000);
        updateTimer($('.timer'), q.time_limit * 1000, q.time_limit);
        return;
      }
      ready?.classList.remove('show');
      updateTimer($('.timer'), ends - now, q.time_limit);
      const allAnswered = state.participant_count > 0 && state.answer_count >= state.participant_count;
      if ((now >= ends + 400 || allAnswered) && autoAdvanced !== `q${idx}`) {
        autoAdvanced = `q${idx}`;
        doAdvance('question');
      }
    };
    loop();
    tick = setInterval(loop, 150);
  }

  function updateLive() {
    if (state.room.status === 'lobby') {
      if ($('#p-count')) $('#p-count').textContent = num(state.participant_count);
      const startBtn = stage.querySelector('[data-act=start]');
      if (startBtn && !startBtn.classList.contains('is-loading')) startBtn.disabled = !state.participant_count;
      refreshPlayers();
    }
    if (state.room.status === 'question' && $('#a-count')) {
      const el = $('#a-count');
      if (el.textContent !== num(state.answer_count)) {
        el.textContent = num(state.answer_count);
        el.parentElement.classList.remove('bump'); void el.offsetWidth; el.parentElement.classList.add('bump');
      }
    }
  }

  function renderReveal() {
    const q = state.question;
    const total = Object.values(state.distribution || {}).reduce((a, b) => a + Number(b), 0);
    const correct = Number(state.distribution?.[state.correct_alternative_id] || 0);
    stage.innerHTML = `
      <div class="q-stage">
        <div class="q-head"><h1 class="q-title">${esc(q.prompt)}</h1>
          <p class="muted">${plural(correct, 'pessoa acertou', 'pessoas acertaram')} de ${plural(state.participant_count, 'participante', 'participantes')}</p></div>
        ${answersHTML(q.alternatives, { correctId: state.correct_alternative_id, distribution: state.distribution || {}, total: Math.max(total, 1) })}
        <div class="stage-actions"><button class="btn btn-primary btn-lg" data-act="advance" data-from="reveal">${icon('trophy', 20)} Ver placar</button></div>
      </div>`;
  }

  async function renderLeaderboard() {
    const last = state.room.current_question_index + 1 >= state.room.total_questions;
    stage.innerHTML = `
      <div class="lb-stage">
        <h1 class="center">Placar</h1>
        <div id="lb">${loadingBlock()}</div>
        <div class="stage-actions"><button class="btn btn-primary btn-lg" data-act="advance" data-from="leaderboard">
          ${last ? `${icon('crown', 20)} Ver pódio` : `${icon('chevron-right', 20)} Próxima pergunta`}</button></div>
      </div>`;
    try {
      const rows = await getLeaderboard(roomId, 5);
      $('#lb').innerHTML = rows.length ? leaderboardHTML(rows, { highlightMe: false }) : '<p class="muted center">Sem participantes.</p>';
    } catch (e) { toastError(e); }
  }

  async function renderFinished() {
    sync.destroy();
    stage.innerHTML = `<div class="final-stage"><h1 class="center">Pódio 🏆</h1><div id="final">${loadingBlock()}</div>
      <div class="stage-actions">
        <a class="btn btn-secondary" href="partidas.html?room=${esc(roomId)}">${icon('chart', 18)} Relatório da partida</a>
        <a class="btn btn-primary" href="criar-sala.html">${icon('play', 18)} Nova partida</a>
        <a class="btn btn-ghost" href="dashboard.html">${icon('home', 18)} Início</a></div></div>`;
    try {
      const rows = await getLeaderboard(roomId, 50);
      $('#final').innerHTML = `${podiumHTML(rows.slice(0, 3).map((r) => ({ ...r, points: r.score, is_me: false })))}
        ${rows.length > 3 ? `<div class="card mt-3 lb-rest">${leaderboardHTML(rows.slice(3).map((r) => ({ ...r, last_points: 0 })), { highlightMe: false })}</div>` : ''}`;
      confetti(document.body);
    } catch (e) { toastError(e); }
  }

  /* -------------------------------- Ações -------------------------------- */
  async function doAdvance(from) {
    if (busy) return;
    busy = true;
    try {
      await advance(roomId, from);
      await sync.refresh();
    } catch (e) {
      toastError(e);
    } finally {
      busy = false;
    }
  }

  on(app, 'click', '[data-act]', async (e, el) => {
    const act = el.dataset.act;
    if (act === 'start') {
      withLoading(el, async () => {
        try { await startGame(roomId); await sync.refresh(); } catch (err) { toastError(err); }
      });
    } else if (act === 'advance') {
      if (el.dataset.from === 'question') autoAdvanced = `q${state.room.current_question_index}`;
      withLoading(el, () => doAdvance(el.dataset.from));
    } else if (act === 'end') {
      const ok = await confirmDialog({ title: 'Encerrar partida', message: state?.room.status === 'lobby' ? 'A sala será cancelada.' : 'A partida será finalizada agora e o pódio exibido.', confirmText: 'Encerrar', danger: true });
      if (!ok) return;
      try { await endGame(roomId); await sync.refresh(); } catch (err) { toastError(err); }
    } else if (act === 'kick') {
      try { await removeParticipant(roomId, el.dataset.id); refreshPlayers(); } catch (err) { toastError(err); }
    } else if (act === 'copy-pin') {
      const text = `Entre na partida em ${pageUrl('entrar.html', { pin: state.room.pin })} — PIN ${state.room.pin}`;
      navigator.clipboard?.writeText(text).then(() => toast('Convite copiado!', 'success'), () => toast(text, 'info', 8000));
    } else if (act === 'qr-zoom') {
      openModal({
        title: `Entrar na sala · PIN ${state.room.pin}`,
        size: 'lg',
        body: `<div class="qr-zoom">${qrSvg(pageUrl('entrar.html', { pin: state.room.pin }), { label: 'QR Code para entrar na sala' })}
          <p class="muted center">Aponte a câmera do celular. O participante só precisa digitar o nome.</p></div>`,
      });
    } else if (act === 'fullscreen') {
      if (document.fullscreenElement) document.exitFullscreen(); else document.documentElement.requestFullscreen?.();
    }
  });
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootFullscreen({ roles: ['admin', 'presenter'] });
if (ctx) init();
