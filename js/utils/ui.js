/**
 * Componentes de feedback: toasts, modal de confirmação, estados de
 * carregamento e vazio.
 */
import { esc } from './dom.js';
import { icon } from '../components/icons.js';

function toastRoot() {
  let root = document.getElementById('toast-root');
  if (!root) {
    root = document.createElement('div');
    root.id = 'toast-root';
    root.setAttribute('aria-live', 'polite');
    document.body.appendChild(root);
  }
  return root;
}

/** @param {'success'|'error'|'info'|'warning'} type */
export function toast(message, type = 'info', ms = 4200) {
  const el = document.createElement('div');
  el.className = `toast toast-${type}`;
  const ic = { success: 'check', error: 'alert', warning: 'alert', info: 'info' }[type];
  el.innerHTML = `${icon(ic, 18)}<span>${esc(message)}</span>`;
  toastRoot().appendChild(el);
  requestAnimationFrame(() => el.classList.add('show'));
  setTimeout(() => {
    el.classList.remove('show');
    setTimeout(() => el.remove(), 300);
  }, ms);
}

export const toastError = (e) => {
  console.error(e);
  toast(e?.message || 'Ocorreu um erro inesperado.', 'error', 6000);
};

/** Modal genérico. Retorna {el, close}. */
export function openModal({ title, body, actions = '', size = '' }) {
  const wrap = document.createElement('div');
  wrap.className = 'modal-backdrop';
  wrap.innerHTML = `
    <div class="modal ${size}" role="dialog" aria-modal="true" aria-label="${esc(title)}">
      <header class="modal-header">
        <h3>${esc(title)}</h3>
        <button class="icon-btn" data-close aria-label="Fechar">${icon('x', 20)}</button>
      </header>
      <div class="modal-body">${body}</div>
      ${actions ? `<footer class="modal-footer">${actions}</footer>` : ''}
    </div>`;
  document.body.appendChild(wrap);
  requestAnimationFrame(() => wrap.classList.add('show'));
  const close = () => {
    wrap.classList.remove('show');
    document.removeEventListener('keydown', onKey);
    setTimeout(() => wrap.remove(), 200);
  };
  const onKey = (e) => e.key === 'Escape' && close();
  document.addEventListener('keydown', onKey);
  wrap.addEventListener('click', (e) => {
    if (e.target === wrap || e.target.closest('[data-close]')) close();
  });
  return { el: wrap, close };
}

/** Confirmação assíncrona: await confirmDialog({...}) → true/false */
export function confirmDialog({ title = 'Confirmar', message, confirmText = 'Confirmar', danger = false }) {
  return new Promise((resolve) => {
    let done = false;
    const { el, close } = openModal({
      title,
      body: `<p class="muted">${esc(message)}</p>`,
      actions: `<button class="btn btn-ghost" data-close>Cancelar</button>
                <button class="btn ${danger ? 'btn-danger' : 'btn-primary'}" data-ok>${esc(confirmText)}</button>`,
    });
    const finish = (v) => { if (!done) { done = true; resolve(v); } };
    el.querySelector('[data-ok]').addEventListener('click', () => { finish(true); close(); });
    el.addEventListener('click', (e) => { if (e.target === el || e.target.closest('[data-close]')) finish(false); });
    el.querySelector('[data-ok]').focus();
  });
}

/** Coloca um botão em estado de carregamento enquanto a promise executa */
export async function withLoading(button, fn) {
  if (!button || button.disabled) return;
  const original = button.innerHTML;
  button.disabled = true;
  button.classList.add('is-loading');
  button.innerHTML = button.classList.contains('icon-btn')
    ? '<span class="spinner spinner-sm spinner-dark"></span>'
    : `<span class="spinner spinner-sm"></span><span>${esc(button.dataset.loadingText || 'Aguarde...')}</span>`;
  try {
    return await fn();
  } finally {
    button.disabled = false;
    button.classList.remove('is-loading');
    button.innerHTML = original;
  }
}

export const loadingBlock = (text = 'Carregando...') =>
  `<div class="loading-block"><span class="spinner"></span><span>${esc(text)}</span></div>`;

export const skeletonCards = (n = 6) =>
  `<div class="grid-cards">${'<div class="card skeleton-card"><div class="skeleton sk-img"></div><div class="skeleton sk-line"></div><div class="skeleton sk-line short"></div></div>'.repeat(n)}</div>`;

export const emptyState = ({ iconName = 'inbox', title, text = '', action = '' }) => `
  <div class="empty-state">
    <div class="empty-icon">${icon(iconName, 32)}</div>
    <h3>${esc(title)}</h3>
    ${text ? `<p class="muted">${esc(text)}</p>` : ''}
    ${action}
  </div>`;

export const errorState = (message, retryLabel = 'Tentar novamente') => `
  <div class="empty-state error">
    <div class="empty-icon">${icon('alert', 32)}</div>
    <h3>Não foi possível carregar</h3>
    <p class="muted">${esc(message)}</p>
    <button class="btn btn-secondary" data-action="retry">${esc(retryLabel)}</button>
  </div>`;
