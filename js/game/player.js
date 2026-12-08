/**
 * Tela do PARTICIPANTE (celular ou computador).
 * Fases: lobby → prepare-se → responder → resposta enviada / tempo esgotado
 *        → resultado da pergunta → placar → pódio final.
 * O participante só envia o id da alternativa; tempo e pontos são do servidor.
 */
import { bootFullscreen, brandHTML } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { podiumHTML } from '../components/podium.js';
import { pageUrl } from '../services/auth.service.js';
import { RoomSync } from '../services/realtime.service.js';
import { submitAnswer, getLeaderboard } from '../services/game.service.js';
import { esc, $, on, getParam } from '../utils/dom.js';
import { num } from '../utils/format.js';
import { toastError, loadingBlock } from '../utils/ui.js';
import {
  timerHTML, updateTimer, answersHTML, questionImageHTML, leaderboardHTML, setConnectionBanner, confetti,
} from './game-ui.js';

const roomId = getParam('room');

function init({ profile }) {
  const app = document.getElementById('app');
  if (!roomId) { window.location.replace(pageUrl('entrar.html')); return; }

  app.className = 'game-screen player-screen';
  app.innerHTML = `
    <header class="game-top">
      ${brandHTML()}
      <div class="player-score" id="score-pill" hidden></div>
    </header>
    <main class="stage" id="stage">${loadingBlock('Conectando à partida...')}</main>
    <footer class="player-footer" id="footer"></footer>`;

  const stage = $('#stage');
  let state = null;
  let lastKey = '';
  let tick = null;
  let submitting = false;
  const sent = new Map(); // índice da pergunta → id da alternativa (envio otimista)

  const sync = new RoomSync(roomId, {
    onState: handleState,
    onError: (e) => {
      if (/não participa|não encontrada|não está/i.test(e.message)) {
        sync.destroy();
        clearInterval(tick);
        stage.innerHTML = `<div class="stage-center">${icon('alert', 48)}<h2>Você não está nesta sala</h2>
          <p class="muted">Você pode ter sido removido pelo apresentador ou a sala foi encerrada.</p>
          <a class="btn btn-primary" href="entrar.html">Entrar com PIN</a></div>`;
      } else console.warn(e);
    },
    onConnection: setConnectionBanner,
    presence: { key: profile.id, name: profile.display_name },
  });
  sync.start();
  window.addEventListener('beforeunload', () => sync.destroy());

  function phaseOf(s) {
    const r = s.room;
    if (r.status !== 'question') return r.status;
    const now = sync.now();
    if (now < new Date(r.question_started_at).getTime()) return 'ready';
    if (s.my_answer || sent.has(r.current_question_index)) return 'sent';
    if (now >= new Date(r.question_ends_at).getTime()) return 'timeout';
    return 'answer';
  }

  function handleState(s) {
    if (s.is_host && !s.me) { window.location.replace(pageUrl('apresentar.html', { room: roomId })); return; }
    state = s;
    const pill = $('#score-pill');
    if (s.me) {
      pill.hidden = false;
      pill.innerHTML = `<span>${esc(s.me.display_name)}</span><strong>${num(s.me.score)}</strong>`;
    }
    $('#footer').textContent = s.room.current_question_index >= 0 && !['finished', 'cancelled'].includes(s.room.status)
      ? `Pergunta ${s.room.current_question_index + 1} de ${s.room.total_questions} · ${s.room.quiz_title}` : s.room.quiz_title;
    rerenderIfNeeded();
  }

  function rerenderIfNeeded() {
    if (!state) return;
    const key = `${state.room.status}:${state.room.current_question_index}:${phaseOf(state)}`;
    if (key === lastKey) {
      if (state.room.status === 'lobby' && $('#lobby-count')) $('#lobby-count').textContent = num(state.participant_count);
      return;
    }
    lastKey = key;
    render();
  }

  function render() {
    clearInterval(tick);
    const phase = phaseOf(state);
    const q = state.question;
    switch (phase) {
      case 'lobby':
        stage.innerHTML = `<div class="stage-center pop-in">
          <div class="big-check">${icon('check', 46)}</div>
          <h1>Você está dentro!</h1>
          <p class="muted">Veja seu nome na tela do apresentador.<br>A partida começará em instantes.</p>
          <div class="nick-tag">${esc(state.me?.display_name || '')}</div>
          <p class="small muted"><span id="lobby-count">${num(state.participant_count)}</span> participante(s) na sala</p>
          <div class="waiting-bars"><span></span><span></span><span></span></div></div>`;
        break;
      case 'ready':
        stage.innerHTML = `<div class="stage-center pop-in">
          <p class="muted">Pergunta ${state.room.current_question_index + 1}</p>
          <h1 class="q-title">${esc(q.prompt)}</h1>
          <div class="ready-big" id="ready-n">3</div></div>`;
        startTick();
        break;
      case 'answer':
        stage.innerHTML = `<div class="q-stage player-q">
          <div class="row-between"><h2 class="q-title-sm">${esc(q.prompt)}</h2>${timerHTML(q.time_limit)}</div>
          ${questionImageHTML(q)}
          ${answersHTML(q.alternatives, { interactive: true })}</div>`;
        startTick();
        break;
      case 'sent': {
        const chosen = state.my_answer?.alternative_id || sent.get(state.room.current_question_index);
        const idx = q.alternatives.findIndex((a) => a.id === chosen);
        stage.innerHTML = `<div class="stage-center pop-in">
          <div class="sent-shape ans-${Math.max(idx, 0)}">${icon(`shape-${Math.max(idx, 0)}`, 52)}</div>
          <h1>Resposta enviada!</h1>
          <p class="muted">Rápido assim? Aguarde o tempo acabar para ver o resultado.</p>
          <div class="waiting-bars"><span></span><span></span><span></span></div></div>`;
        break;
      }
      case 'timeout':
        stage.innerHTML = `<div class="stage-center pop-in"><div class="big-x">${icon('clock', 46)}</div>
          <h1>Tempo esgotado</h1><p class="muted">Aguardando o resultado da pergunta...</p></div>`;
        break;
      case 'reveal': {
        const a = state.my_answer;
        const correctAlt = q.alternatives.find((x) => x.id === state.correct_alternative_id);
        const ok = a?.is_correct;
        stage.innerHTML = `<div class="stage-center feedback ${ok ? 'is-correct' : 'is-wrong'} pop-in">
          <div class="${ok ? 'big-check' : 'big-x'}">${icon(ok ? 'check' : 'x', 52)}</div>
          <h1>${ok ? 'Correto!' : a ? 'Não foi dessa vez' : 'Sem resposta'}</h1>
          ${ok ? `<div class="points-gain">+${num(a.points)}</div>` : ''}
          ${!ok && correctAlt ? `<p>Resposta certa: <strong>${esc(correctAlt.text)}</strong></p>` : ''}
          <p class="muted">Total: <strong>${num(state.me?.score)}</strong> pontos</p></div>`;
        if (ok) confetti(document.body, 40);
        else stage.querySelector('.feedback')?.classList.add('shake');
        break;
      }
      case 'leaderboard':
        stage.innerHTML = `<div class="lb-stage"><div id="my-pos" class="my-pos">${loadingBlock()}</div><div id="lb"></div></div>`;
        loadBoard(5);
        break;
      case 'finished':
        sync.destroy();
        stage.innerHTML = `<div class="final-stage"><h1 class="center">Fim de jogo!</h1>
          <div id="my-pos" class="my-pos"></div><div id="final">${loadingBlock()}</div>
          <div class="stage-actions"><a class="btn btn-primary" href="historico.html">${icon('history', 18)} Meu histórico</a>
          <a class="btn btn-secondary" href="dashboard.html">${icon('home', 18)} Início</a></div></div>`;
        loadFinal();
        break;
      case 'cancelled':
        sync.destroy();
        stage.innerHTML = `<div class="stage-center"><h2>A partida foi cancelada pelo apresentador.</h2>
          <a class="btn btn-primary" href="dashboard.html">Voltar ao início</a></div>`;
        break;
      default: break;
    }
  }

  function startTick() {
    const r = state.room;
    const started = new Date(r.question_started_at).getTime();
    const ends = new Date(r.question_ends_at).getTime();
    const total = state.question.time_limit;
    tick = setInterval(() => {
      const now = sync.now();
      if ($('#ready-n')) $('#ready-n').textContent = Math.max(1, Math.ceil((started - now) / 1000));
      if ($('.timer')) updateTimer($('.timer'), ends - now, total);
      rerenderIfNeeded();
    }, 150);
    if ($('.timer')) updateTimer($('.timer'), ends - sync.now(), total);
  }

  async function loadBoard(limit) {
    try {
      const rows = await getLeaderboard(roomId, 500);
      const me = rows.find((r) => r.is_me);
      $('#my-pos').innerHTML = me
        ? `<span class="muted">Sua posição</span><strong>${me.position}º</strong><span>${num(me.score)} pontos</span>`
        : '';
      $('#lb').innerHTML = leaderboardHTML(rows.slice(0, limit));
    } catch (e) { toastError(e); }
  }

  async function loadFinal() {
    try {
      const rows = await getLeaderboard(roomId, 500);
      const me = rows.find((r) => r.is_me);
      $('#my-pos').innerHTML = me ? `<span class="muted">Você terminou em</span><strong>${me.position}º</strong><span>${num(me.score)} pontos · ${me.correct_count} acertos</span>` : '';
      $('#final').innerHTML = podiumHTML(rows.slice(0, 3).map((r) => ({ ...r, points: r.score })));
      if (me && me.position <= 3) confetti(document.body);
    } catch (e) { toastError(e); }
  }

  on(stage, 'click', '[data-answer]', async (e, el) => {
    if (submitting || !state || state.room.status !== 'question') return;
    const idx = state.room.current_question_index;
    if (sent.has(idx)) return;
    submitting = true;
    el.classList.add('chosen');
    stage.querySelectorAll('[data-answer]').forEach((b) => { b.disabled = true; });
    try {
      await submitAnswer(roomId, el.dataset.answer);
      sent.set(idx, el.dataset.answer);
      if (navigator.vibrate) navigator.vibrate(30);
    } catch (err) {
      // "já respondeu" = estado consistente; outros erros liberam nova tentativa
      if (/já respondeu/i.test(err.message)) sent.set(idx, el.dataset.answer);
      else {
        toastError(err);
        stage.querySelectorAll('[data-answer]').forEach((b) => { b.disabled = false; });
        el.classList.remove('chosen');
      }
    } finally {
      submitting = false;
      sync.refresh();
      rerenderIfNeeded();
    }
  });
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootFullscreen();
if (ctx) init(ctx);
