/**
 * Desafio individual: instruções → perguntas no próprio ritmo → resultado.
 * O cronômetro de cada pergunta começa no servidor e não reinicia ao recarregar.
 */
import { bootFullscreen, brandHTML } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { coverHTML } from '../components/quiz-card.js';
import { pageUrl } from '../services/auth.service.js';
import { getQuiz } from '../services/quiz.service.js';
import { startAttempt, getQuestion, submitAnswer } from '../services/solo.service.js';
import { esc, $, on, getParam } from '../utils/dom.js';
import { num, plural } from '../utils/format.js';
import { toastError, loadingBlock, withLoading } from '../utils/ui.js';
import { timerHTML, updateTimer, answersHTML, questionImageHTML, confetti } from '../game/game-ui.js';

const quizId = getParam('quiz');

function init() {
  const app = document.getElementById('app');
  app.className = 'game-screen solo-screen';
  app.innerHTML = `
    <header class="game-top">${brandHTML()}
      <div class="game-top-info" id="progress-info"></div>
      <a class="btn btn-ghost btn-sm" href="biblioteca.html">${icon('x', 16)} Sair</a></header>
    <div class="solo-progress"><span id="progress-bar"></span></div>
    <main class="stage" id="stage">${loadingBlock()}</main>`;
  const stage = $('#stage');

  let attemptId = null;
  let current = null; // resposta de solo_get_question
  let clockOffset = 0;
  let tick = null;
  let answering = false;

  async function intro() {
    if (!quizId) { window.location.replace(pageUrl('biblioteca.html')); return; }
    try {
      const quiz = await getQuiz(quizId);
      if (!quiz || quiz.status !== 'published') throw new Error('Este quiz não está disponível.');
      stage.innerHTML = `
        <div class="solo-intro pop-in"><div class="card">
          ${coverHTML(quiz, 'quiz-detail-cover')}
          <div class="solo-intro-body">
            <span class="badge badge-brand">Desafio individual</span>
            <h1 class="mt-1">${esc(quiz.title)}</h1>
            <p class="muted">${esc(quiz.description || '')}</p>
            <ul class="rules">
              <li>${icon('list', 18)} ${plural(quiz.question_count, 'pergunta', 'perguntas')}</li>
              <li>${icon('clock', 18)} Cada pergunta tem um tempo limite — o relógio continua mesmo se você sair da página.</li>
              <li>${icon('zap', 18)} Quanto mais rápido acertar, mais pontos você ganha.</li>
              <li>${icon('trophy', 18)} Apenas a sua primeira tentativa concluída conta para o ranking.</li>
              <li>${icon('eye', 18)} ${quiz.allow_review ? 'Você poderá revisar as respostas ao final.' : 'A revisão das respostas não está habilitada para este quiz.'}</li>
            </ul>
            <button class="btn btn-primary btn-lg btn-block" data-act="start" data-loading-text="Preparando...">${icon('play', 20)} Começar desafio</button>
          </div></div></div>`;
    } catch (e) {
      stage.innerHTML = `<div class="stage-center"><h2>${esc(e.message)}</h2><a class="btn btn-primary" href="biblioteca.html">Voltar à biblioteca</a></div>`;
    }
  }

  async function begin() {
    const res = await startAttempt(quizId);
    attemptId = res.attempt_id;
    await nextQuestion();
  }

  async function nextQuestion() {
    clearInterval(tick);
    stage.innerHTML = loadingBlock();
    const t0 = Date.now();
    const data = await getQuestion(attemptId);
    if (data.status !== 'in_progress') {
      window.location.replace(pageUrl('resultado.html', { attempt: attemptId }));
      return;
    }
    clockOffset = new Date(data.server_now).getTime() - (t0 + Date.now()) / 2;
    current = data;
    const q = data.question;
    $('#progress-info').innerHTML = `<span class="muted small">Pergunta ${data.index + 1} de ${data.total}</span>
      <span class="badge badge-brand">${num(data.score)} pts</span>`;
    $('#progress-bar').style.width = `${(data.index / data.total) * 100}%`;
    stage.innerHTML = `
      <div class="q-stage pop-in">
        <div class="row-between"><h1 class="q-title grow">${esc(q.prompt)}</h1></div>
        <div class="q-middle">${timerHTML(q.time_limit)}${questionImageHTML(q) || '<div></div>'}<div></div></div>
        ${answersHTML(q.alternatives, { interactive: true })}
      </div>`;
    answering = false;
    const ends = new Date(data.ends_at).getTime();
    const loop = () => {
      const left = ends - (Date.now() + clockOffset);
      updateTimer($('.timer'), left, q.time_limit);
      if (left <= 0 && !answering) answer(null);
    };
    loop();
    tick = setInterval(loop, 150);
  }

  async function answer(alternativeId, el) {
    if (answering) return;
    answering = true;
    clearInterval(tick);
    stage.querySelectorAll('[data-answer]').forEach((b) => { b.disabled = true; });
    el?.classList.add('chosen');
    try {
      const r = await submitAnswer(attemptId, alternativeId);
      showFeedback(r, alternativeId);
    } catch (e) {
      // Se já foi respondida (ex.: duas abas), apenas avança
      if (/já respondeu|concluída/i.test(e.message)) return nextQuestion();
      toastError(e);
      answering = false;
      stage.querySelectorAll('[data-answer]').forEach((b) => { b.disabled = false; });
    }
  }

  function showFeedback(r, chosenId) {
    const q = current.question;
    const ok = r.is_correct;
    stage.innerHTML = `
      <div class="q-stage">
        <div class="stage-center feedback ${ok ? 'is-correct' : 'is-wrong'} pop-in" style="flex:0">
          <div class="${ok ? 'big-check' : 'big-x'}">${icon(ok ? 'check' : r.timed_out ? 'clock' : 'x', 46)}</div>
          <h1>${ok ? 'Correto!' : r.timed_out ? 'Tempo esgotado' : 'Resposta incorreta'}</h1>
          ${ok ? `<div class="points-gain">+${num(r.points)}</div>` : ''}
        </div>
        ${answersHTML(q.alternatives, { correctId: r.correct_alternative_id, chosenId })}
        <div class="stage-actions"><button class="btn btn-primary btn-lg" data-act="next" data-loading-text="Carregando...">
          ${r.finished ? `${icon('trophy', 20)} Ver resultado` : `Próxima pergunta ${icon('arrow-right', 20)}`}</button></div>
      </div>`;
    $('#progress-info .badge').textContent = `${num(r.score)} pts`;
    $('#progress-bar').style.width = `${(r.index / r.total) * 100}%`;
    if (ok) confetti(document.body, 30);
    if (r.finished) current.finished = true;
    stage.querySelector('[data-act=next]').focus();
  }

  on(stage, 'click', '[data-answer]', (e, el) => answer(el.dataset.answer, el));
  on(stage, 'click', '[data-act]', (e, el) => {
    if (el.dataset.act === 'start') withLoading(el, () => begin().catch(toastError));
    if (el.dataset.act === 'next') {
      if (current?.finished) window.location.href = pageUrl('resultado.html', { attempt: attemptId });
      else withLoading(el, () => nextQuestion().catch(toastError));
    }
  });

  intro();
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootFullscreen();
if (ctx) init();
