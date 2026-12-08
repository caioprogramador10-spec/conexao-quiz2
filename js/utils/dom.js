/**
 * Utilitários de DOM. Regra do projeto: TODO texto vindo do banco ou do
 * usuário passa por esc() antes de entrar em innerHTML.
 */
export const $ = (sel, root = document) => root.querySelector(sel);
export const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
export const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ESC[c]);

/** Apenas URLs http(s) são aceitas em src/href vindos do banco */
export function safeUrl(url) {
  try {
    const u = new URL(url, window.location.href);
    return u.protocol === 'https:' || u.protocol === 'http:' ? esc(u.href) : '';
  } catch {
    return '';
  }
}

/** Cria um elemento a partir de uma string HTML */
export function fromHTML(html) {
  const t = document.createElement('template');
  t.innerHTML = html.trim();
  return t.content.firstElementChild;
}

export function getParam(name) {
  return new URLSearchParams(window.location.search).get(name);
}

/** Delegação de eventos: on(root, 'click', '[data-action]', handler) */
export function on(root, event, selector, handler) {
  root.addEventListener(event, (ev) => {
    const target = ev.target.closest(selector);
    if (target && root.contains(target)) handler(ev, target);
  });
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export function debounce(fn, ms = 300) {
  let t;
  return (...args) => {
    clearTimeout(t);
    t = setTimeout(() => fn(...args), ms);
  };
}
