/**
 * Resultado de uma tentativa individual + revisão das respostas (se permitida).
 */
import { bootPage } from '../components/layout.js';
import { icon, ANSWER_LETTERS } from '../components/icons.js';
import { getResult } from '../services/solo.service.js';
import { esc, safeUrl, getParam } from '../utils/dom.js';
import { num, pct, seconds, dateTime } from '../utils/format.js';
import { loadingBlock, errorState } from '../utils/ui.js';


async function load(main) {
  const id = getParam('attempt');
  main.innerHTML = loadingBlock('Calculando resultado...');
  try {
    if (!id) throw new Error('Tentativa não informada.');
    const { attempt: a, review, review_allowed: allowed, counts_for_ranking: counts } = await getResult(id);
    const accuracy = a.total_questions ? (a.correct_count * 100) / a.total_questions : 0;
    const msg = accuracy >= 80 ? 'Excelente desempenho! 🎉' : accuracy >= 50 ? 'Bom trabalho! Continue praticando.' : 'Não desanime — revise e tente outros quizzes.';

    main.innerHTML = `
      <section class="card result-hero">
        <div class="score-ring" style="--p:${Math.round(accuracy)}"><span>${Math.round(accuracy)}%</span></div>
        <h2>${esc(a.quiz_title)}</h2>
        <p class="muted">${msg}</p>
        ${a.status !== 'completed' ? '<span class="badge badge-draft">Tentativa em andamento</span>' : ''}
        ${counts === false ? '<p class="hint">Esta tentativa não conta para o ranking (somente a primeira conclusão conta).</p>' : ''}
        <div class="row mt-2" style="justify-content:center">
          <a class="btn btn-primary" href="desafio.html?quiz=${esc(a.quiz_id)}">${icon('refresh', 18)} ${a.status === 'completed' ? 'Jogar novamente' : 'Continuar'}</a>
          <a class="btn btn-secondary" href="ranking.html?quiz=${esc(a.quiz_id)}">${icon('trophy', 18)} Ranking do quiz</a>
          <a class="btn btn-ghost" href="biblioteca.html">${icon('library', 18)} Biblioteca</a>
        </div>
      </section>

      <section class="grid-4 mt-3">
        <div class="card stat-card"><div class="stat-icon bg-grad-1">${icon('star', 22)}</div><div><div class="stat-value">${num(a.score)}</div><div class="stat-label">Pontos</div></div></div>
        <div class="card stat-card"><div class="stat-icon bg-grad-2">${icon('check', 22)}</div><div><div class="stat-value">${a.correct_count}/${a.total_questions}</div><div class="stat-label">Acertos</div></div></div>
        <div class="card stat-card"><div class="stat-icon bg-grad-3">${icon('target', 22)}</div><div><div class="stat-value">${pct(accuracy)}</div><div class="stat-label">Taxa de acerto</div></div></div>
        <div class="card stat-card"><div class="stat-icon bg-grad-4">${icon('clock', 22)}</div><div><div class="stat-value">${seconds(a.total_response_ms)}</div><div class="stat-label">Tempo total</div></div></div>
      </section>

      <section class="mt-4">
        <h2 class="section-title">${icon('eye')} Revisão das respostas</h2>
        ${!allowed ? '<div class="card muted">A revisão das respostas não está habilitada para este quiz.</div>'
          : !review ? '<div class="card muted">A revisão fica disponível quando a tentativa é concluída.</div>'
          : `<div class="stack">${review.map((r, i) => `
            <article class="card review-item ${r.is_correct ? 'correct' : 'wrong'}">
              <div class="row-between"><strong>${i + 1}. ${esc(r.prompt)}</strong>
                <span class="badge ${r.is_correct ? 'badge-published' : 'badge-live'}">${r.is_correct ? `+${num(r.points)} pts` : r.timed_out ? 'Tempo esgotado' : 'Incorreta'}</span></div>
              ${r.image_url ? `<img src="${safeUrl(r.image_url)}" alt="" style="max-height:160px;border-radius:12px;object-fit:contain">` : ''}
              <div class="review-alts">${(r.alternatives || []).map((alt, k) => `
                <div class="review-alt ${alt.id === r.correct_alternative_id ? 'correct' : ''} ${alt.id === r.chosen_alternative_id && !r.is_correct ? 'chosen-wrong' : ''}">
                  <strong>${ANSWER_LETTERS[k]}</strong> ${esc(alt.text)}
                  ${alt.id === r.chosen_alternative_id ? '<span class="hint">(sua resposta)</span>' : ''}</div>`).join('')}
              </div>
              <span class="hint">Tempo de resposta: ${seconds(r.response_ms)}</span>
            </article>`).join('')}</div>`}
      </section>
      <p class="hint mt-3">Iniciado em ${dateTime(a.started_at)}${a.finished_at ? ` · concluído em ${dateTime(a.finished_at)}` : ''}</p>`;
  } catch (e) {
    main.innerHTML = errorState(e.message);
    main.querySelector('[data-action=retry]').onclick = () => load(main);
  }
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'history', title: 'Resultado' });
if (ctx) load(ctx.main);
