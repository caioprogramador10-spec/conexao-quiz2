/**
 * Pódio visual dos três primeiros colocados (ranking e fim de partida).
 * @param {Array<{display_name:string, avatar_url?:string, points?:number, score?:number, is_me?:boolean}>} top
 */
import { esc } from '../utils/dom.js';
import { num } from '../utils/format.js';
import { avatarHTML } from './layout.js';
import { icon } from './icons.js';

export function podiumHTML(top, { unit = 'pts' } = {}) {
  if (!top?.length) return '';
  // Ordem visual: 2º, 1º, 3º
  const order = [top[1], top[0], top[2]];
  const places = [2, 1, 3];
  return `
    <div class="podium" role="list" aria-label="Pódio">
      ${order.map((p, i) => {
        if (!p) return '<div class="podium-col empty"></div>';
        const place = places[i];
        const value = p.points ?? p.score ?? 0;
        return `
          <div class="podium-col place-${place} ${p.is_me ? 'is-me' : ''}" role="listitem" style="animation-delay:${[0.5, 1, 0][i]}s">
            <div class="podium-person">
              ${place === 1 ? `<span class="podium-crown">${icon('crown', 26)}</span>` : ''}
              ${avatarHTML({ display_name: p.display_name, avatar_url: p.avatar_url }, place === 1 ? 76 : 62)}
              <strong class="podium-name">${esc(p.display_name)}</strong>
              <span class="podium-score">${num(value)} ${esc(unit)}</span>
            </div>
            <div class="podium-block"><span>${place}º</span></div>
          </div>`;
      }).join('')}
    </div>`;
}
