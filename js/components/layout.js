/**
 * Shell da aplicação: navegação lateral, barra superior, tema e logout.
 * Cada página chama bootPage() — que também aplica a guarda de autenticação.
 */
import { CONFIG } from '../config/config.js';
import { requireAuth, signOut, ROLE_LABEL, pageUrl } from '../services/auth.service.js';
import { esc, safeUrl, getParam } from '../utils/dom.js';
import { initials } from '../utils/format.js';
import { toast, toastError, confirmDialog } from '../utils/ui.js';
import { icon } from './icons.js';

const NAV = [
  { id: 'dashboard', label: 'Início', href: 'dashboard.html', icon: 'home' },
  { id: 'library', label: 'Biblioteca de quizzes', href: 'biblioteca.html', icon: 'library' },
  { id: 'editor', label: 'Criar quiz', href: 'editor-quiz.html', icon: 'plus', roles: ['admin', 'presenter'] },
  { id: 'matches', label: 'Partidas', href: 'partidas.html', icon: 'gamepad' },
  { id: 'ranking', label: 'Ranking', href: 'ranking.html', icon: 'trophy' },
  { id: 'history', label: 'Histórico', href: 'historico.html', icon: 'history' },
  { id: 'admin', label: 'Administração', href: 'administracao.html', icon: 'shield', roles: ['admin'] },
  { id: 'settings', label: 'Configurações', href: 'configuracoes.html', icon: 'settings' },
];

/* ---------------- Tema ---------------- */
export function currentTheme() {
  return document.documentElement.getAttribute('data-theme') || 'dark';
}
export function setTheme(theme) {
  document.documentElement.setAttribute('data-theme', theme);
  try { localStorage.setItem('cq-theme', theme); } catch { /* modo privado */ }
}
export function toggleTheme() {
  setTheme(currentTheme() === 'dark' ? 'light' : 'dark');
}

export function avatarHTML(profile, size = 36) {
  const name = profile?.display_name || profile?.full_name || profile?.email || '?';
  const url = profile?.avatar_url ? safeUrl(profile.avatar_url) : '';
  return url
    ? `<img class="avatar" style="width:${size}px;height:${size}px" src="${url}" alt="" loading="lazy">`
    : `<span class="avatar avatar-initials" style="width:${size}px;height:${size}px;font-size:${Math.round(size / 2.6)}px">${esc(initials(name))}</span>`;
}

/** Sair. Quem entrou só com o nome é avisado: ao sair, perde o acesso a esse histórico. */
export async function confirmSignOut(profile) {
  if (!profile?.email) {
    const ok = await confirmDialog({
      title: 'Sair da plataforma',
      message: 'Você entrou só com o nome. Ao sair, seus pontos e histórico ficam guardados, mas o próximo acesso começará como um novo participante.',
      confirmText: 'Sair mesmo assim',
      danger: true,
    });
    if (!ok) return;
  }
  await signOut();
}

export function brandHTML() {
  return `<a class="brand" href="dashboard.html" aria-label="${esc(CONFIG.APP_NAME)}">
      <img class="brand-logo" src="assets/logo.png" alt="" width="38" height="38">
      <span class="brand-name">${esc(CONFIG.APP_NAME)}</span>
    </a>`;
}

/* ------------------------------------------------------------------
   Menu sem piscar ao trocar de página
   Cada item do menu abre uma página nova. Antes, a página nova ficava só
   com o carregando até o Supabase confirmar o login, e o menu sumia e
   voltava (a tela "piscava"). Agora o menu é desenhado na hora com os
   dados de exibição guardados nesta aba (nome, foto e papel — só para
   montar o menu). A checagem de login continua igual logo em seguida;
   se algo mudou, o menu é redesenhado. Quem garante as permissões
   continua sendo o banco, não este cache.
   ------------------------------------------------------------------ */
const SHELL_KEY = 'cq-shell';

function shellProfile(p) {
  return { role: p.role, display_name: p.display_name, full_name: p.full_name, email: p.email, avatar_url: p.avatar_url };
}
function readShellCache() {
  try { return JSON.parse(sessionStorage.getItem(SHELL_KEY) || 'null'); } catch { return null; }
}
function writeShellCache(p) {
  try { sessionStorage.setItem(SHELL_KEY, JSON.stringify(shellProfile(p))); } catch { /* modo privado */ }
}

let shellEventsBound = false;

function renderShell({ active, title, profile, actions = '' }) {
  const items = NAV.filter((n) => !n.roles || n.roles.includes(profile.role));
  document.body.classList.add('has-shell');
  const app = document.getElementById('app');
  app.className = 'shell';
  app.innerHTML = `
    <aside class="sidebar" id="sidebar">
      <div class="sidebar-top">${brandHTML()}
        <button class="icon-btn only-mobile" data-action="close-nav" aria-label="Fechar menu">${icon('x')}</button>
      </div>
      <a class="btn btn-primary btn-block sidebar-cta" href="entrar.html">${icon('door', 18)}<span>Entrar com PIN</span></a>
      <nav class="nav" aria-label="Navegação principal">
        ${items.map((n) => `
          <a class="nav-item ${n.id === active ? 'active' : ''}" href="${n.href}" ${n.id === active ? 'aria-current="page"' : ''}>
            ${icon(n.icon, 20)}<span>${n.label}</span>
          </a>`).join('')}
      </nav>
      <div class="sidebar-user">
        ${avatarHTML(profile, 38)}
        <div class="sidebar-user-info">
          <strong>${esc(profile.display_name || profile.full_name)}</strong>
          <span class="role-pill role-${esc(profile.role)}">${esc(ROLE_LABEL[profile.role])}</span>
        </div>
        <button class="icon-btn" data-action="logout" title="Sair" aria-label="Sair">${icon('logout', 18)}</button>
      </div>
    </aside>
    <div class="sidebar-overlay" data-action="close-nav"></div>
    <div class="main-area">
      <header class="topbar">
        <button class="icon-btn only-mobile" data-action="open-nav" aria-label="Abrir menu">${icon('menu')}</button>
        <h1 class="topbar-title">${esc(title)}</h1>
        <div class="topbar-actions">
          ${actions}
          <span class="conn-indicator" id="conn-indicator" hidden title="Sem conexão">${icon('wifi-off', 18)}</span>
          <button class="icon-btn" data-action="theme" aria-label="Alternar tema" title="Alternar tema">
            ${icon(currentTheme() === 'dark' ? 'sun' : 'moon', 18)}
          </button>
        </div>
      </header>
      <main class="content" id="main" tabindex="-1"></main>
    </div>`;

  // os eventos ficam no #app, que não é recriado: liga uma vez só
  if (shellEventsBound) return document.getElementById('main');
  shellEventsBound = true;

  app.addEventListener('click', async (e) => {
    const btn = e.target.closest('[data-action]');
    if (!btn) return;
    const a = btn.dataset.action;
    if (a === 'logout') confirmSignOut(currentProfile).catch(toastError);
    if (a === 'open-nav') app.classList.add('nav-open');
    if (a === 'close-nav') app.classList.remove('nav-open');
    if (a === 'theme') {
      toggleTheme();
      btn.innerHTML = icon(currentTheme() === 'dark' ? 'sun' : 'moon', 18);
    }
  });

  const conn = document.getElementById('conn-indicator');
  const upd = () => { conn.hidden = navigator.onLine; };
  window.addEventListener('online', () => { upd(); toast('Conexão restabelecida.', 'success'); });
  window.addEventListener('offline', () => { upd(); toast('Você está sem conexão.', 'warning'); });
  upd();

  return document.getElementById('main');
}

/**
 * Inicializa uma página autenticada.
 * @param {{active:string, title:string, roles?:string[], actions?:string}} opts
 */
let currentProfile = null;

export async function bootPage(opts) {
  try {
    // 1) desenha o menu na hora, com o que ficou guardado da página anterior
    const cached = readShellCache();
    let drawn = null;
    if (cached && (!opts.roles || opts.roles.includes(cached.role))) {
      currentProfile = cached;
      const m = renderShell({ ...opts, profile: cached });
      m.innerHTML = '<div class="page-loader page-loader-inline"><span class="spinner"></span></div>';
      drawn = JSON.stringify(cached);
    }

    // 2) confere o login de verdade (igual antes)
    const ctx = await requireAuth({ roles: opts.roles });
    if (!ctx) return null;
    currentProfile = ctx.profile;
    writeShellCache(ctx.profile);

    // 3) só redesenha se o menu ainda não existe ou se nome/foto/papel mudaram
    let main;
    if (drawn && drawn === JSON.stringify(shellProfile(ctx.profile))) {
      main = document.getElementById('main');
      main.innerHTML = '';
    } else {
      main = renderShell({ ...opts, profile: ctx.profile });
    }
    if (getParam('denied')) toast('Você não tem permissão para acessar aquela página.', 'warning');
    return { ...ctx, main };
  } catch (e) {
    const app = document.getElementById('app');
    app.innerHTML = `<div class="fatal"><h2>Não foi possível iniciar</h2><p>${esc(e.message)}</p>
      <a class="btn btn-primary" href="${esc(pageUrl('login.html'))}">Ir para o login</a></div>`;
    return null;
  }
}

/** Página sem shell (telas de jogo em tela cheia) — apenas guarda de auth */
export async function bootFullscreen(opts = {}) {
  try {
    const ctx = await requireAuth({ roles: opts.roles });
    return ctx;
  } catch (e) {
    toastError(e);
    return null;
  }
}
