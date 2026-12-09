/**
 * Entrada em sala por PIN (também usada para reconectar à mesma sala).
 * Pelo QR Code (entrar.html?pin=123456) o PIN já vem preenchido: quem ainda não
 * entrou na plataforma digita só o nome, que cria o acesso e entra na sala.
 */
import { bootFullscreen, brandHTML } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { getSession, signInWithName, pageUrl } from '../services/auth.service.js';
import { isConfigured } from '../services/supabase.js';
import { joinRoom } from '../services/game.service.js';
import { esc, $, getParam } from '../utils/dom.js';
import { toastError, withLoading } from '../utils/ui.js';


function render(profile) {
  let loggedIn = Boolean(profile);
  const app = document.getElementById('app');
  const savedName = sessionStorage.getItem('pq-nick')
    || (profile ? profile.display_name || (profile.full_name || '').split(' ')[0] : '') || '';
  const pinParam = (getParam('pin') || '').replace(/\D/g, '').slice(0, 6);
  const fromQr = pinParam.length === 6;

  app.className = 'game-screen join-screen';
  app.innerHTML = `
    <header class="game-top">${brandHTML()}
      ${loggedIn ? `<a class="btn btn-ghost btn-sm" href="dashboard.html">${icon('home', 16)} Início</a>` : ''}</header>
    <main class="join-main">
      <form class="join-card card" id="join-form" novalidate>
        <div class="center"><div class="join-icon">${icon('door', 34)}</div>
          <h1>Entrar na partida</h1>
          <p class="muted">${fromQr ? 'Digite seu nome para entrar na sala.' : 'Digite o PIN exibido na tela do apresentador.'}</p></div>
        <div class="field"><label for="pin">PIN do jogo</label>
          <input id="pin" class="input pin-big" inputmode="numeric" maxlength="6" autocomplete="off" placeholder="000000" value="${esc(pinParam)}" required></div>
        <div class="field"><label for="nick">Seu nome</label>
          <input id="nick" class="input" maxlength="24" autocomplete="name" value="${esc(savedName)}" placeholder="Ex.: Ana Souza" required>
          <span class="hint">É assim que você aparecerá no placar (2 a 24 caracteres).</span></div>
        <button class="btn btn-primary btn-lg btn-block" type="submit" data-loading-text="Entrando...">Entrar ${icon('arrow-right', 18)}</button>
      </form>
    </main>`;

  const pin = $('#pin');
  pin.addEventListener('input', () => { pin.value = pin.value.replace(/\D/g, ''); });
  (pin.value.length === 6 ? $('#nick') : pin).focus();

  $('#join-form').addEventListener('submit', (e) => {
    e.preventDefault();
    const btn = e.target.querySelector('button[type=submit]');
    withLoading(btn, async () => {
      try {
        if (pin.value.length !== 6) throw new Error('O PIN deve ter 6 dígitos.');
        const name = $('#nick').value.trim().replace(/\s+/g, ' ');
        if (name.length < 2) throw new Error('Digite seu nome (pelo menos 2 letras).');
        if (!loggedIn) {
          await signInWithName(name); // cria o acesso só com o nome
          loggedIn = true;
        }
        const roomId = await joinRoom(pin.value, name);
        sessionStorage.setItem('pq-nick', name);
        window.location.href = pageUrl('jogar.html', { room: roomId });
      } catch (err) {
        toastError(err);
        $('#join-form').classList.add('shake');
        setTimeout(() => $('#join-form').classList.remove('shake'), 500);
      }
    });
  });
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
let session = null;
try { session = isConfigured ? await getSession() : null; } catch { session = null; }
if (session || !isConfigured) {
  const ctx = await bootFullscreen();
  if (ctx) render(ctx.profile);
} else {
  render(null);
}
