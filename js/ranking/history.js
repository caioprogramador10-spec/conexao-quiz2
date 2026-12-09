/**
 * Histórico individual: indicadores pessoais, tentativas em andamento e
 * todos os jogos concluídos (ao vivo e individuais).
 */
import { bootPage } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { getMyStats, getMyHistory } from '../services/ranking.service.js';
import { listMyAttempts } from '../services/solo.service.js';
import { esc, $ } from '../utils/dom.js';
import { num, pct, dateTime } from '../utils/format.js';
import { loadingBlock, emptyState, errorState } from '../utils/ui.js';


async function load({ profile, main }) {
  main.innerHTML = loadingBlock('Carregando seu histórico...');
  try {
    const [stats, history, attempts] = await Promise.all([
      getMyStats(), getMyHistory(profile.id, 200), listMyAttempts(profile.id, 50),
    ]);
    const acc = stats.questions > 0 ? (stats.correct * 100) / stats.questions : 0;
    const open = attempts.filter((a) => a.status === 'in_progress');

    const cards = [
      ['star', 'Pontuação no ranking', num(stats.points), 1],
      ['gamepad', 'Jogos concluídos', `${num(stats.games)}`, 2],
      ['target', 'Taxa de acertos', pct(acc), 3],
      ['trophy', 'Posição geral', stats.rank_position ? `${stats.rank_position}º de ${num(stats.ranked_players)}` : '—', 4],
      ['crown', 'Vitórias ao vivo', num(stats.wins), 1],
      ['medal', 'Pódios ao vivo', num(stats.podiums), 3],
      ['zap', 'Partidas ao vivo', num(stats.live_games), 2],
      ['calendar', 'Posição no mês', stats.rank_month_position ? `${stats.rank_month_position}º` : '—', 4],
    ];

    main.innerHTML = `
      <section class="grid-4">${cards.map(([ic, label, value, g]) => `
        <div class="card stat-card"><div class="stat-icon bg-grad-${g}">${icon(ic, 22)}</div>
          <div><div class="stat-value">${esc(value)}</div><div class="stat-label">${label}</div></div></div>`).join('')}</section>

      ${open.length ? `<section class="mt-4"><h2 class="section-title">${icon('clock')} Desafios em andamento</h2>
        <div class="grid-cards">${open.map((a) => `<div class="card">
          <strong>${esc(a.quiz_title)}</strong><p class="muted small">Iniciado em ${dateTime(a.started_at)}</p>
          <a class="btn btn-primary btn-sm" href="desafio.html?quiz=${esc(a.quiz_id)}">${icon('play', 16)} Continuar</a></div>`).join('')}</div></section>` : ''}

      <section class="mt-4"><h2 class="section-title">${icon('history')} Jogos concluídos</h2>
        ${history.length ? `<div class="table-wrap"><table class="table">
          <thead><tr><th>Data</th><th>Quiz</th><th>Modo</th><th class="num">Pontos</th><th class="num">Acertos</th><th class="num">Colocação</th><th></th></tr></thead>
          <tbody>${history.map((h) => `<tr>
            <td>${dateTime(h.created_at)}</td>
            <td><strong>${esc(h.quiz_title)}</strong>${!h.counts_for_ranking ? ' <span class="badge" title="Somente a primeira tentativa conta">fora do ranking</span>' : ''}</td>
            <td>${h.source === 'live' ? '<span class="badge badge-live">Ao vivo</span>' : '<span class="badge badge-brand">Individual</span>'}</td>
            <td class="num"><strong>${num(h.points)}</strong></td>
            <td class="num">${h.correct_count}/${h.question_count}</td>
            <td class="num">${h.final_position ? `${h.final_position}º` : '—'}</td>
            <td>${h.source === 'live' && h.room_id ? `<a class="btn btn-ghost btn-sm" href="partidas.html?room=${esc(h.room_id)}">Detalhes</a>`
              : h.attempt_id ? `<a class="btn btn-ghost btn-sm" href="resultado.html?attempt=${esc(h.attempt_id)}">Revisar</a>` : ''}</td>
          </tr>`).join('')}</tbody></table></div>`
        : emptyState({ iconName: 'history', title: 'Você ainda não concluiu nenhum jogo', text: 'Participe de uma partida ao vivo ou faça um desafio individual.',
            action: `<a class="btn btn-primary mt-2" href="biblioteca.html">${icon('play', 18)} Jogar agora</a>` })}
      </section>`;
  } catch (e) {
    main.innerHTML = errorState(e.message);
    main.querySelector('[data-action=retry]').onclick = () => load({ profile, main });
  }
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'history', title: 'Histórico' });
if (ctx) load(ctx);
