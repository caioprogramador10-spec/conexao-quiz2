/**
 * Configurações do usuário: perfil, foto, tema e sessão.
 * Somente display_name, full_name e avatar_url podem ser alterados (GRANT por
 * coluna + trigger protect_profile_fields no banco).
 */
import { bootPage, avatarHTML, setTheme, currentTheme, confirmSignOut } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { ROLE_LABEL, pageUrl } from '../services/auth.service.js';
import { supabase, run } from '../services/supabase.js';
import { uploadImage } from '../services/storage.service.js';
import { esc, $ } from '../utils/dom.js';
import { dateTime } from '../utils/format.js';
import { toast, toastError, withLoading, confirmDialog } from '../utils/ui.js';


function render({ profile, main }) {
  main.innerHTML = `
    <div class="grid-2">
      <form class="card stack" id="profile-form">
        <div class="card-title">${icon('user', 18)} Meu perfil</div>
        <div class="settings-avatar">
          <span id="avatar-slot">${avatarHTML(profile, 84)}</span>
          <div class="stack" style="gap:8px">
            <label class="btn btn-secondary btn-sm">${icon('upload', 16)} Alterar foto<input type="file" id="avatar-file" accept="image/png,image/jpeg,image/webp" hidden></label>
            ${profile.avatar_url ? `<button type="button" class="btn btn-ghost btn-sm" id="avatar-remove">${icon('trash', 16)} Remover foto</button>` : ''}
            <span class="hint">PNG, JPG ou WEBP até 2 MB</span>
          </div>
        </div>
        <div class="field"><label for="full">Nome completo</label><input class="input" id="full" maxlength="120" value="${esc(profile.full_name)}"></div>
        <div class="field"><label for="disp">Nome de exibição</label><input class="input" id="disp" maxlength="40" value="${esc(profile.display_name)}">
          <span class="hint">Usado nos rankings e sugerido ao entrar em partidas.</span></div>
        <button class="btn btn-primary" type="submit" data-loading-text="Salvando...">Salvar perfil</button>
      </form>

      <div class="stack">
        <div class="card stack">
          <div class="card-title">${icon('lock', 18)} Conta</div>
          <div class="field"><span class="label">Forma de acesso</span><strong>${profile.email ? esc(profile.email) : 'Somente nome (neste navegador)'}</strong>
            ${profile.email ? '' : '<span class="hint">Se você sair, um novo acesso começará do zero. Para manter pontos e histórico, continue usando este navegador.</span>'}</div>
          <div class="field"><span class="label">Permissão</span><span class="role-pill role-${esc(profile.role)}">${esc(ROLE_LABEL[profile.role])}</span>
            <span class="hint">Permissões são definidas por um administrador.</span></div>
          <div class="field"><span class="label">Membro desde</span><span>${dateTime(profile.created_at)}</span></div>
        </div>
        <div class="card stack">
          <div class="card-title">${icon('sun', 18)} Aparência</div>
          <div class="tabs" id="theme-tabs">
            <button type="button" class="tab ${currentTheme() === 'dark' ? 'active' : ''}" data-theme-set="dark">${icon('moon', 16)} Escuro</button>
            <button type="button" class="tab ${currentTheme() === 'light' ? 'active' : ''}" data-theme-set="light">${icon('sun', 16)} Claro</button>
          </div>
        </div>
        <div class="card stack">
          <div class="card-title">${icon('logout', 18)} Sessão</div>
          <div class="row">
            <button class="btn btn-secondary" id="logout">${icon('logout', 16)} Sair</button>
            ${profile.email ? '<button class="btn btn-ghost" id="logout-all">Sair de todos os dispositivos</button>' : ''}
          </div>
        </div>
      </div>
    </div>`;

  async function updateProfile(fields) {
    await run(supabase.from('profiles').update(fields).eq('id', profile.id));
    Object.assign(profile, fields);
  }

  $('#profile-form').addEventListener('submit', (e) => {
    e.preventDefault();
    withLoading(e.target.querySelector('button[type=submit]'), async () => {
      const full = $('#full').value.trim();
      const disp = $('#disp').value.trim();
      if (disp.length < 2) return toast('O nome de exibição deve ter ao menos 2 caracteres.', 'warning');
      try {
        await updateProfile({ full_name: full, display_name: disp });
        toast('Perfil atualizado.', 'success');
        setTimeout(() => window.location.reload(), 600);
      } catch (err) { toastError(err); }
    });
  });

  $('#avatar-file').addEventListener('change', async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    try {
      const url = await uploadImage('avatars', file, profile.id, 2);
      await updateProfile({ avatar_url: url });
      $('#avatar-slot').innerHTML = avatarHTML(profile, 84);
      toast('Foto atualizada.', 'success');
    } catch (err) { toastError(err); }
  });

  $('#avatar-remove')?.addEventListener('click', async () => {
    try { await updateProfile({ avatar_url: null }); window.location.reload(); } catch (err) { toastError(err); }
  });

  $('#theme-tabs').addEventListener('click', (e) => {
    const b = e.target.closest('[data-theme-set]');
    if (!b) return;
    setTheme(b.dataset.themeSet);
    $('#theme-tabs').querySelectorAll('.tab').forEach((t) => t.classList.toggle('active', t === b));
  });

  $('#logout').addEventListener('click', () => confirmSignOut(profile));
  $('#logout-all')?.addEventListener('click', async () => {
    if (!(await confirmDialog({ title: 'Sair de todos os dispositivos', message: 'Todas as suas sessões ativas serão encerradas.', confirmText: 'Sair de todos' }))) return;
    try { await supabase.auth.signOut({ scope: 'global' }); } catch (err) { toastError(err); }
    window.location.replace(pageUrl('login.html'));
  });
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'settings', title: 'Configurações' });
if (ctx) render(ctx);
