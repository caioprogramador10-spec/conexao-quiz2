/**
 * Confirmação de exclusão de quiz (biblioteca e administração).
 * Resolve { ok, keepScores }.
 */
import { openModal } from '../utils/ui.js';
import { esc } from '../utils/dom.js';

export function confirmDeleteQuiz(title = '') {
  return new Promise((resolve) => {
    let done = false;
    const { el, close } = openModal({
      title: 'Excluir quiz',
      body: `
        <p>${title ? `<strong>${esc(title)}</strong><br>` : ''}O quiz, as perguntas e as partidas dele serão apagados. Não é possível desfazer.</p>
        <label class="switch mt-2"><input type="checkbox" id="keep-scores" checked>
          <span>Manter nos rankings os pontos que os participantes já ganharam</span></label>
        <p class="hint">Desmarque para apagar também esses pontos (por exemplo, se o quiz era só um teste).</p>
        <p class="hint">Se quiser apenas tirar o quiz da biblioteca, use <strong>Arquivar</strong>.</p>`,
      actions: `<button class="btn btn-ghost" data-close>Cancelar</button>
                <button class="btn btn-danger" data-ok>Excluir quiz</button>`,
    });
    const finish = (v) => { if (!done) { done = true; resolve(v); } };
    el.querySelector('[data-ok]').addEventListener('click', () => {
      finish({ ok: true, keepScores: el.querySelector('#keep-scores').checked });
      close();
    });
    el.addEventListener('click', (e) => {
      if (e.target === el || e.target.closest('[data-close]')) finish({ ok: false });
    });
    document.addEventListener('keydown', function onKey(e) {
      if (e.key === 'Escape') { finish({ ok: false }); document.removeEventListener('keydown', onKey); }
    });
  });
}
