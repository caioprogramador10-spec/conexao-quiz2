/**
 * Peças de interface compartilhadas pelas telas de jogo (apresentador,
 * participante e desafio individual).
 */
import { esc, safeUrl } from '../utils/dom.js';
import { num } from '../utils/format.js';
import { icon } from '../components/icons.js';

/** Cronômetro circular. Atualize com updateTimer(). */
export function timerHTML(total) {
  return `<div class="timer" data-total="${total}" aria-live="off">
      <svg viewBox="0 0 100 100" aria-hidden="true"><circle class="timer-track" cx="50" cy="50" r="44"/>
      <circle class="timer-bar" cx="50" cy="50" r="44" pathLength="100"/></svg>
      <span class="timer-value">${total}</span></div>`;
}

export function updateTimer(el, remainingMs, totalSec) {
  if (!el) return;
  const rem = Math.max(0, remainingMs);
  const secs = Math.ceil(rem / 1000);
  const ratio = totalSec > 0 ? rem / (totalSec * 1000) : 0;
  el.querySelector('.timer-value').textContent = secs;
  el.querySelector('.timer-bar').style.strokeDashoffset = String(100 - ratio * 100);
  el.classList.toggle('urgent', secs <= 5 && rem > 0);
}

/** Alternativas como botões grandes coloridos */
export function answersHTML(alternatives, { interactive = false, correctId = null, chosenId = null, distribution = null, total = 0 } = {}) {
  const reveal = !!correctId;
  return `<div class="answer-grid ${reveal ? 'revealed' : ''}">
    ${alternatives.map((a, i) => {
      const isCorrect = reveal && a.id === correctId;
      const isChosen = chosenId && a.id === chosenId;
      const count = distribution ? Number(distribution[a.id] || 0) : null;
      const pctW = count != null && total > 0 ? Math.round((count / total) * 100) : 0;
      const cls = [
        `ans-${i}`,
        reveal && !isCorrect ? 'dim' : '',
        isCorrect ? 'correct' : '',
        isChosen ? 'chosen' : '',
      ].join(' ');
      const tag = interactive ? 'button' : 'div';
      return `<${tag} class="answer-btn ${cls}" ${interactive ? `data-answer="${esc(a.id)}" aria-label="Alternativa ${i + 1}: ${esc(a.text)}"` : ''}>
          <span class="ans-shape">${icon(`shape-${i}`, 28)}</span>
          <span class="ans-text">${esc(a.text)}</span>
          ${isCorrect ? `<span class="ans-check">${icon('check', 22)}</span>` : ''}
          ${count != null ? `<span class="ans-count">${num(count)}</span><span class="ans-bar" style="width:${pctW}%"></span>` : ''}
        </${tag}>`;
    }).join('')}
  </div>`;
}

export function questionImageHTML(q) {
  const url = q?.image_url ? safeUrl(q.image_url) : '';
  return url ? `<div class="q-image"><img src="${url}" alt="Imagem da pergunta"></div>` : '';
}

/** Placar (top N) para ranking intermediário */
export function leaderboardHTML(rows, { highlightMe = true } = {}) {
  return `<ol class="lb-list">
    ${rows.map((r, i) => `
      <li class="lb-row ${highlightMe && r.is_me ? 'is-me' : ''}" style="animation-delay:${i * 0.06}s">
        <span class="lb-pos">${r.position}</span>
        <span class="lb-name">${esc(r.display_name)}</span>
        ${r.last_points > 0 ? `<span class="lb-delta">+${num(r.last_points)}</span>` : ''}
        <span class="lb-score">${num(r.score)}</span>
      </li>`).join('')}
  </ol>`;
}

/** Faixa de status de conexão */
export function setConnectionBanner(ok) {
  let el = document.getElementById('conn-banner');
  if (!el) {
    el = document.createElement('div');
    el.id = 'conn-banner';
    el.className = 'conn-banner';
    el.innerHTML = `${icon('wifi-off', 18)}<span>Conexão perdida. Tentando reconectar...</span>`;
    document.body.appendChild(el);
  }
  el.classList.toggle('show', !ok);
}

/** Pequena celebração com confetes em CSS */
export function confetti(container, n = 80) {
  const colors = ['#2f5bff', '#00ceb9', '#ff5ca8', '#f59e0b', '#22c55e'];
  const box = document.createElement('div');
  box.className = 'confetti';
  for (let i = 0; i < n; i++) {
    const s = document.createElement('span');
    s.style.left = `${Math.random() * 100}%`;
    s.style.background = colors[i % colors.length];
    s.style.animationDelay = `${Math.random() * 1.5}s`;
    s.style.animationDuration = `${2.5 + Math.random() * 2}s`;
    s.style.transform = `rotate(${Math.random() * 360}deg)`;
    box.appendChild(s);
  }
  container.appendChild(box);
  setTimeout(() => box.remove(), 6000);
}
