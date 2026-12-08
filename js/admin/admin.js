/**
 * Painel administrativo. Acesso de tela restrito a admin; cada operação é
 * revalidada no banco (RLS + RPCs com is_admin()).
 */
import { bootPage, avatarHTML } from '../components/layout.js';
import { icon } from '../components/icons.js';
import { ROLE_LABEL } from '../services/auth.service.js';
import {
  getOverview, listUsers, setUserRole, setUserActive, listDomains, addDomain, setDomainActive, deleteDomain,
  listSettings, saveSetting, listResults, listLogs,
  updateUser, deleteUser, updateRoom, deleteRoom, updateScore, deleteScore, updateDomain,
} from '../services/admin.service.js';
import { listQuizzes, setQuizStatus, deleteQuiz, STATUS_LABEL } from '../services/quiz.service.js';
import { confirmDeleteQuiz } from '../components/delete-quiz-dialog.js';
import { listRooms, ROOM_STATUS_LABEL } from '../services/game.service.js';
import { esc, $, on, debounce } from '../utils/dom.js';
import { num, pct, dateTime, relative, ACTIVITY_LABEL } from '../utils/format.js';
import { loadingBlock, emptyState, errorState, toast, toastError, confirmDialog, withLoading, openModal } from '../utils/ui.js';


/** Botões padrão de Editar / Excluir de uma linha */
function rowActions(kind, id, { canDelete = true, deleteTitle = 'Excluir' } = {}) {
  return `<div class="row" style="gap:6px;flex-wrap:nowrap">
    <button class="btn btn-ghost btn-sm" data-edit="${kind}" data-id="${esc(id)}">${icon('edit', 14)} Editar</button>
    <button class="btn btn-ghost btn-sm text-danger" data-del="${kind}" data-id="${esc(id)}" ${canDelete ? '' : `disabled title="${esc(deleteTitle)}"`}>${icon('trash', 14)} Excluir</button>
  </div>`;
}

/**
 * Janela de edição. fields: [{ id, label, type: 'text'|'number'|'select'|'checkbox', value, options, min, max, hint }]
 * onSave(values) pode lançar erro: a janela continua aberta e o erro aparece.
 */
function editDialog({ title, fields, onSave }) {
  const fieldHTML = (f) => {
    if (f.type === 'select') {
      return `<div class="field"><label for="ed-${f.id}">${esc(f.label)}</label>
        <select class="select" id="ed-${f.id}" ${f.disabled ? 'disabled' : ''}>${f.options.map(([v, l]) =>
          `<option value="${esc(v)}" ${String(f.value) === String(v) ? 'selected' : ''}>${esc(l)}</option>`).join('')}</select>
        ${f.hint ? `<span class="hint">${esc(f.hint)}</span>` : ''}</div>`;
    }
    if (f.type === 'checkbox') {
      return `<label class="switch"><input type="checkbox" id="ed-${f.id}" ${f.value ? 'checked' : ''} ${f.disabled ? 'disabled' : ''}>
        <span>${esc(f.label)}</span></label>${f.hint ? `<span class="hint">${esc(f.hint)}</span>` : ''}`;
    }
    return `<div class="field"><label for="ed-${f.id}">${esc(f.label)}</label>
      <input class="input" id="ed-${f.id}" type="${f.type || 'text'}" value="${esc(f.value ?? '')}"
        ${f.min != null ? `min="${f.min}"` : ''} ${f.max != null ? `max="${f.max}"` : ''} ${f.maxlength ? `maxlength="${f.maxlength}"` : ''}>
      ${f.hint ? `<span class="hint">${esc(f.hint)}</span>` : ''}</div>`;
  };
  const { el, close } = openModal({
    title,
    body: `<form class="stack" id="edit-form">${fields.map(fieldHTML).join('')}<button type="submit" hidden></button></form>`,
    actions: `<button class="btn btn-ghost" data-close>Cancelar</button>
              <button class="btn btn-primary" data-save data-loading-text="Salvando...">Salvar</button>`,
  });
  const read = () => Object.fromEntries(fields.map((f) => {
    const input = el.querySelector(`#ed-${f.id}`);
    if (f.type === 'checkbox') return [f.id, input.checked];
    if (f.type === 'number') return [f.id, input.value === '' ? null : Number(input.value)];
    return [f.id, input.value.trim()];
  }));
  const save = () => withLoading(el.querySelector('[data-save]'), async () => {
    try { await onSave(read()); close(); } catch (err) { toastError(err); }
  });
  el.querySelector('[data-save]').addEventListener('click', save);
  el.querySelector('#edit-form').addEventListener('submit', (e) => { e.preventDefault(); save(); });
  el.querySelector('input, select')?.focus();
}

const TABS = [
  ['overview', 'Indicadores', 'chart'],
  ['users', 'Usuários', 'users'],
  ['quizzes', 'Quizzes', 'library'],
  ['rooms', 'Partidas', 'gamepad'],
  ['results', 'Resultados', 'trophy'],
  ['logs', 'Auditoria', 'history'],
  ['config', 'Configurações', 'settings'],
];

function init({ profile, main }) {
  let lastUsers = async () => [];
  let roomsById = new Map();
  let scoresById = new Map();
  let tab = new URLSearchParams(location.search).get('tab') || 'overview';
  main.innerHTML = `
    <div class="tabs admin-tabs mb-3">${TABS.map(([id, label, ic]) =>
      `<button class="tab" data-tab="${id}">${icon(ic, 16)} ${label}</button>`).join('')}</div>
    <div id="panel"></div>`;
  const panel = $('#panel');

  const renderers = { overview, users, quizzes, rooms, results, logs, config };

  function show() {
    main.querySelectorAll('[data-tab]').forEach((t) => t.classList.toggle('active', t.dataset.tab === tab));
    history.replaceState(null, '', `${location.pathname}?tab=${tab}`);
    panel.innerHTML = loadingBlock();
    panel.onchange = null;
    (renderers[tab] || overview)().catch((e) => {
      panel.innerHTML = errorState(e.message);
    });
  }
  on(main, 'click', '[data-tab]', (e, el) => { tab = el.dataset.tab; show(); });
  on(panel, 'click', '[data-action=retry]', show);

  /* ------------------------------ Indicadores ------------------------------ */
  async function overview() {
    const o = await getOverview();
    const byRole = o.users_by_role || {};
    const qs = o.quizzes_by_status || {};
    const daily = o.daily_games || [];
    const max = Math.max(1, ...daily.map((d) => d.games));
    const cards = [
      ['users', 'Usuários ativos', `${num(o.users_active)} / ${num(o.users_total)}`, 1],
      ['library', 'Quizzes publicados', num(qs.published || 0), 2],
      ['gamepad', 'Partidas ao vivo finalizadas', num(o.rooms_total), 3],
      ['target', 'Taxa média de acertos', pct(o.accuracy), 4],
      ['zap', 'Salas abertas agora', num(o.rooms_live), 2],
      ['history', 'Jogos nos últimos 30 dias', num(o.games_30d), 1],
      ['check', 'Respostas registradas', num(o.answers_total), 4],
      ['user', 'Novos usuários (30 dias)', num(o.new_users_30d), 3],
    ];
    panel.innerHTML = `
      <section class="grid-4">${cards.map(([ic, l, v, g]) => `<div class="card stat-card"><div class="stat-icon bg-grad-${g}">${icon(ic, 22)}</div>
        <div><div class="stat-value">${esc(v)}</div><div class="stat-label">${l}</div></div></div>`).join('')}</section>
      <section class="grid-2 mt-3">
        <div class="card"><div class="card-title">${icon('chart', 18)} Jogos por dia (últimos 14 dias)</div>
          <div class="bar-chart" role="img" aria-label="Jogos concluídos por dia">
            ${daily.map((d) => `<div class="bar-col" title="${esc(d.day)}: ${d.games} jogo(s)">
              <span class="bar-val">${d.games || ''}</span>
              <span class="bar" style="height:${(d.games / max) * 100}%"></span>
              <span class="bar-label">${esc(String(d.day).slice(8, 10))}/${esc(String(d.day).slice(5, 7))}</span></div>`).join('')}
          </div></div>
        <div class="card"><div class="card-title">${icon('trophy', 18)} Quizzes mais jogados</div>
          ${(o.top_quizzes || []).length ? `<table class="table"><thead><tr><th>Quiz</th><th class="num">Jogos</th><th class="num">Acertos</th></tr></thead>
            <tbody>${o.top_quizzes.map((t) => `<tr><td style="white-space:normal">${esc(t.title)}</td><td class="num">${num(t.plays)}</td><td class="num">${pct(t.accuracy)}</td></tr>`).join('')}</tbody></table>`
            : '<p class="muted">Ainda não há jogos concluídos.</p>'}
          <div class="row mt-2 small">
            ${Object.entries(ROLE_LABEL).map(([k, l]) => `<span class="role-pill role-${k}">${l}: ${num(byRole[k] || 0)}</span>`).join('')}
            <span class="badge badge-draft">Rascunhos: ${num(qs.draft || 0)}</span>
            <span class="badge badge-archived">Arquivados: ${num(qs.archived || 0)}</span>
          </div></div>
      </section>`;
  }

  /* ------------------------------- Usuários -------------------------------- */
  async function users() {
    panel.innerHTML = `
      <div class="toolbar"><div class="search-box">${icon('search', 18)}<input class="input" id="u-search" type="search" placeholder="Buscar por nome ou e-mail"></div>
        <select class="select" id="u-role" style="max-width:200px"><option value="">Todos os perfis</option>
          ${Object.entries(ROLE_LABEL).map(([k, l]) => `<option value="${k}">${l}</option>`).join('')}</select></div>
      <div id="u-list">${loadingBlock()}</div>`;
    const draw = async () => {
      const box = $('#u-list');
      try {
        const list = await listUsers({ search: $('#u-search').value.trim(), role: $('#u-role').value });
        box.innerHTML = list.length ? `<div class="table-wrap"><table class="table">
          <thead><tr><th>Usuário</th><th>Acesso</th><th>Permissão</th><th>Status</th><th>Último acesso</th><th>Cadastro</th><th>Ações</th></tr></thead>
          <tbody>${list.map((u) => {
            const self = u.id === profile.id;
            return `<tr>
              <td><div class="row" style="gap:10px;flex-wrap:nowrap">${avatarHTML(u, 32)}<div><strong>${esc(u.full_name || u.display_name)}</strong>
                <div class="hint">${esc(u.display_name)}</div></div></div></td>
              <td>${u.email ? esc(u.email) : '<span class="muted">Só nome</span>'}</td>
              <td><select class="select select-sm" data-role="${esc(u.id)}" ${self ? 'disabled title="Você não pode alterar a própria permissão"' : ''}>
                ${Object.entries(ROLE_LABEL).map(([k, l]) => `<option value="${k}" ${u.role === k ? 'selected' : ''}>${l}</option>`).join('')}</select></td>
              <td><label class="switch"><input type="checkbox" data-active="${esc(u.id)}" ${u.active ? 'checked' : ''} ${self ? 'disabled' : ''}>
                <span class="small">${u.active ? 'Ativo' : 'Inativo'}</span></label></td>
              <td>${esc(relative(u.last_seen_at))}</td>
              <td>${dateTime(u.created_at)}</td>
              <td>${rowActions('user', u.id, { canDelete: !self, deleteTitle: 'Você não pode excluir a própria conta' })}</td></tr>`;
          }).join('')}</tbody></table></div>`
          : emptyState({ iconName: 'users', title: 'Nenhum usuário encontrado' });
      } catch (e) { box.innerHTML = errorState(e.message); }
    };
    lastUsers = async () => listUsers({ search: $('#u-search').value.trim(), role: $('#u-role').value });
    $('#u-search').addEventListener('input', debounce(draw, 350));
    $('#u-role').addEventListener('change', draw);
    panel.onchange = async (e) => {
      const roleSel = e.target.closest('[data-role]');
      const act = e.target.closest('[data-active]');
      try {
        if (roleSel) {
          const ok = await confirmDialog({ title: 'Alterar permissão', message: `Alterar a permissão para "${ROLE_LABEL[roleSel.value]}"?` });
          if (!ok) return draw();
          await setUserRole(roleSel.dataset.role, roleSel.value);
          toast('Permissão atualizada.', 'success');
        }
        if (act) {
          if (!act.checked) {
            const ok = await confirmDialog({ title: 'Desativar usuário', message: 'O usuário perderá o acesso à plataforma até ser reativado.', confirmText: 'Desativar', danger: true });
            if (!ok) return draw();
          }
          await setUserActive(act.dataset.active, act.checked);
          toast(act.checked ? 'Usuário reativado.' : 'Usuário desativado.', 'success');
          draw();
        }
      } catch (err) { toastError(err); draw(); }
    };
    await draw();
  }

  /* -------------------------------- Quizzes -------------------------------- */
  async function quizzes() {
    panel.onchange = null;
    const list = await listQuizzes({ limit: 300 });
    panel.innerHTML = list.length ? `<div class="table-wrap"><table class="table">
      <thead><tr><th>Título</th><th>Status</th><th class="num">Perguntas</th><th>Atualizado</th><th>Ações</th></tr></thead>
      <tbody>${list.map((q) => `<tr><td><strong>${esc(q.title)}</strong></td>
        <td><span class="badge badge-${esc(q.status)}">${esc(STATUS_LABEL[q.status])}</span></td>
        <td class="num">${q.question_count}</td><td>${esc(relative(q.updated_at))}</td>
        <td><div class="row" style="gap:6px;flex-wrap:nowrap">
          <a class="btn btn-ghost btn-sm" href="editor-quiz.html?id=${esc(q.id)}">${icon('edit', 14)} Editar</a>
          ${q.status !== 'published' ? `<button class="btn btn-secondary btn-sm" data-qs="published" data-id="${esc(q.id)}">Publicar</button>` : ''}
          ${q.status !== 'archived' ? `<button class="btn btn-ghost btn-sm" data-qs="archived" data-id="${esc(q.id)}">Arquivar</button>` : ''}
          ${q.status === 'archived' ? `<button class="btn btn-ghost btn-sm" data-qs="draft" data-id="${esc(q.id)}">Restaurar</button>` : ''}
          <button class="btn btn-ghost btn-sm text-danger" data-del="quiz" data-id="${esc(q.id)}" data-title="${esc(q.title)}">${icon('trash', 14)} Excluir</button>
        </div></td></tr>`).join('')}</tbody></table></div>`
      : emptyState({ iconName: 'library', title: 'Nenhum quiz cadastrado' });
  }
  on(panel, 'click', '[data-qs]', (e, el) => withLoading(el, async () => {
    try { await setQuizStatus(el.dataset.id, el.dataset.qs); toast('Status atualizado.', 'success'); quizzes(); } catch (err) { toastError(err); }
  }));

  /* ------------------------------- Partidas -------------------------------- */
  async function rooms() {
    panel.onchange = null;
    const list = await listRooms({ limit: 200 });
    roomsById = new Map(list.map((r) => [r.id, r]));
    panel.innerHTML = list.length ? `<div class="table-wrap"><table class="table">
      <thead><tr><th>Quiz</th><th>PIN</th><th>Status</th><th>Criada</th><th>Finalizada</th><th>Ações</th></tr></thead>
      <tbody>${list.map((r) => {
        const open = !['finished', 'cancelled'].includes(r.status);
        return `<tr><td><strong>${esc(r.quiz_title)}</strong></td><td class="mono">${esc(r.pin)}</td>
        <td><span class="badge ${open ? 'badge-live' : 'badge-published'}">${esc(ROOM_STATUS_LABEL[r.status])}</span></td>
        <td>${dateTime(r.created_at)}</td><td>${dateTime(r.finished_at)}</td>
        <td><div class="row" style="gap:6px;flex-wrap:nowrap">
          <a class="btn btn-ghost btn-sm" href="${open ? `apresentar.html?room=${esc(r.id)}` : `partidas.html?room=${esc(r.id)}`}">${open ? 'Controlar' : 'Relatório'}</a>
          ${rowActions('room', r.id)}</div></td></tr>`;
      }).join('')}</tbody></table></div>`
      : emptyState({ iconName: 'gamepad', title: 'Nenhuma partida realizada' });
  }

  /* ------------------------------ Resultados ------------------------------- */
  async function results() {
    panel.onchange = null;
    const list = await listResults(200);
    scoresById = new Map(list.map((r) => [r.id, r]));
    panel.innerHTML = list.length ? `<div class="table-wrap"><table class="table">
      <thead><tr><th>Data</th><th>Funcionário</th><th>Quiz</th><th>Modo</th><th class="num">Pontos</th><th class="num">Acertos</th><th class="num">Colocação</th><th>Ações</th></tr></thead>
      <tbody>${list.map((r) => `<tr><td>${dateTime(r.created_at)}</td>
        <td><strong>${esc(r.profiles?.display_name || '')}</strong><div class="hint">${esc(r.profiles?.email || 'Acesso por nome')}</div></td>
        <td>${esc(r.quiz_title)}</td><td>${r.source === 'live' ? 'Ao vivo' : 'Individual'}</td>
        <td class="num">${num(r.points)}</td><td class="num">${r.correct_count}/${r.question_count}</td>
        <td class="num">${r.final_position ? `${r.final_position}º` : '—'}</td>
        <td>${rowActions('score', r.id)}</td></tr>`).join('')}</tbody></table></div>`
      : emptyState({ iconName: 'trophy', title: 'Nenhum resultado registrado' });
  }

  /* ------------------------------- Auditoria ------------------------------- */
  async function logs() {
    panel.onchange = null;
    const list = await listLogs(200);
    panel.innerHTML = `<p class="muted small mb-2">${icon('lock', 14)} A auditoria é somente leitura: registra quem editou ou excluiu cada item e não pode ser alterada, nem pelo administrador.</p>` + (list.length ? `<div class="table-wrap"><table class="table">
      <thead><tr><th>Quando</th><th>Usuário</th><th>Ação</th><th>Detalhes</th></tr></thead>
      <tbody>${list.map((l) => `<tr><td>${dateTime(l.created_at)}</td><td>${esc(l.profiles?.display_name || l.profiles?.email || '—')}</td>
        <td>${esc(ACTIVITY_LABEL[l.action] || l.action)}</td>
        <td class="hint" style="white-space:normal">${esc(Object.keys(l.metadata || {}).length ? JSON.stringify(l.metadata) : '')}</td></tr>`).join('')}</tbody></table></div>`
      : emptyState({ iconName: 'history', title: 'Nenhum registro' }));
  }

  /* ----------------------------- Configurações ----------------------------- */
  async function config() {
    panel.onchange = null;
    const [domains, settings] = await Promise.all([listDomains(), listSettings()]);
    const get = (k, d) => settings.find((s) => s.key === k)?.value ?? d;
    panel.innerHTML = `
      <div class="grid-2">
        <div class="card"><div class="card-title">${icon('mail', 18)} Domínios corporativos autorizados</div>
          <p class="muted small">Vale para contas com e-mail e senha, como a do administrador. Quem entra só com o nome não depende desta lista.</p>
          <form class="row" id="dom-form"><input class="input grow" id="dom-input" placeholder="empresa.com.br" required>
            <button class="btn btn-primary" type="submit">${icon('plus', 16)} Adicionar</button></form>
          <ul class="domain-list mt-2">${domains.map((d) => `<li>
            <span class="mono">@${esc(d.domain)}</span>
            <label class="switch small"><input type="checkbox" data-dom-active="${esc(d.id)}" ${d.active ? 'checked' : ''}> ${d.active ? 'Ativo' : 'Inativo'}</label>
            <button class="icon-btn" data-dom-edit="${esc(d.id)}" data-domain="${esc(d.domain)}" aria-label="Editar domínio" title="Editar">${icon('edit', 16)}</button>
            <button class="icon-btn danger" data-dom-del="${esc(d.id)}" aria-label="Remover domínio" title="Excluir">${icon('trash', 16)}</button></li>`).join('')
            || '<li class="muted">Nenhum domínio cadastrado — não é possível criar novas contas com e-mail.</li>'}</ul>
        </div>
        <div class="card"><div class="card-title">${icon('settings', 18)} Preferências gerais</div>
          <form class="stack" id="set-form">
            <div class="field"><label for="org">Nome da organização</label><input class="input" id="org" maxlength="80" value="${esc(get('org_name', ''))}"></div>
            <div class="field"><label for="tz">Fuso horário dos rankings</label>
              <select class="select" id="tz">${['America/Sao_Paulo', 'America/Manaus', 'America/Belem', 'America/Fortaleza', 'America/Recife', 'America/Cuiaba', 'America/Rio_Branco', 'America/Noronha', 'UTC']
                .map((z) => `<option ${get('timezone', 'America/Sao_Paulo') === z ? 'selected' : ''}>${z}</option>`).join('')}</select>
              <span class="hint">Define quando começam a semana e o mês nos rankings.</span></div>
            <button class="btn btn-primary" type="submit" data-loading-text="Salvando...">Salvar preferências</button>
          </form></div>
      </div>`;

    $('#dom-form').addEventListener('submit', async (e) => {
      e.preventDefault();
      const v = $('#dom-input').value.trim().toLowerCase().replace(/^@/, '');
      if (!/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(v)) return toast('Domínio inválido. Ex.: empresa.com.br', 'warning');
      try { await addDomain(v, profile.id); toast('Domínio adicionado.', 'success'); config(); } catch (err) { toastError(err); }
    });
    $('#set-form').addEventListener('submit', (e) => {
      e.preventDefault();
      withLoading(e.target.querySelector('button'), async () => {
        try {
          await saveSetting('org_name', $('#org').value.trim(), profile.id);
          await saveSetting('timezone', $('#tz').value, profile.id);
          toast('Preferências salvas.', 'success');
        } catch (err) { toastError(err); }
      });
    });
    panel.onchange = async (e) => {
      const el = e.target.closest('[data-dom-active]');
      if (!el) return;
      try { await setDomainActive(el.dataset.domActive, el.checked); toast('Domínio atualizado.', 'success'); config(); } catch (err) { toastError(err); }
    };
  }
  on(panel, 'click', '[data-dom-edit]', (e, el) => editDialog({
    title: 'Editar domínio',
    fields: [{ id: 'domain', label: 'Domínio', value: el.dataset.domain, hint: 'Ex.: empresa.com.br (sem @)' }],
    onSave: async ({ domain }) => {
      const v = domain.toLowerCase().replace(/^@/, '');
      if (!/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(v)) throw new Error('Domínio inválido. Ex.: empresa.com.br');
      await updateDomain(el.dataset.domEdit, v);
      toast('Domínio atualizado.', 'success');
      config();
    },
  }));
  on(panel, 'click', '[data-dom-del]', async (e, el) => {
    if (!(await confirmDialog({ title: 'Remover domínio', message: 'Não será mais possível criar contas com e-mail deste domínio. Contas existentes continuam ativas.', confirmText: 'Remover', danger: true }))) return;
    try { await deleteDomain(el.dataset.domDel); toast('Domínio removido.', 'success'); config(); } catch (err) { toastError(err); }
  });

  /* --------------------------- Editar / excluir ---------------------------- */
  on(panel, 'click', '[data-edit]', async (e, el) => {
    const id = el.dataset.id;
    try {
      if (el.dataset.edit === 'user') {
        const u = (await lastUsers()).find((x) => x.id === id);
        if (!u) return toast('Usuário não encontrado.', 'warning');
        const self = u.id === profile.id;
        editDialog({
          title: 'Editar usuário',
          fields: [
            { id: 'name', label: 'Nome', value: u.display_name || u.full_name, maxlength: 40 },
            { id: 'role', label: 'Permissão', type: 'select', value: u.role, options: Object.entries(ROLE_LABEL), disabled: self,
              hint: self ? 'Você não pode alterar a própria permissão.' : '' },
            { id: 'active', label: 'Acesso ativo', type: 'checkbox', value: u.active, disabled: self },
          ],
          onSave: async (v) => {
            if (v.name.length < 2) throw new Error('Informe um nome com pelo menos 2 letras.');
            await updateUser(id, { displayName: v.name, role: v.role, active: v.active });
            toast('Usuário atualizado.', 'success');
            show();
          },
        });
      }
      if (el.dataset.edit === 'room') {
        const r = roomsById.get(id);
        editDialog({
          title: 'Editar partida',
          fields: [{ id: 'title', label: 'Título exibido', value: r?.quiz_title, maxlength: 120,
            hint: 'Muda o nome da partida nas listas, relatórios e resultados.' }],
          onSave: async ({ title }) => { await updateRoom(id, title); toast('Partida atualizada.', 'success'); show(); },
        });
      }
      if (el.dataset.edit === 'score') {
        const r = scoresById.get(id);
        editDialog({
          title: 'Editar resultado',
          fields: [
            { id: 'points', label: 'Pontos', type: 'number', value: r?.points, min: 0 },
            { id: 'correct', label: `Acertos (de ${r?.question_count ?? 0})`, type: 'number', value: r?.correct_count, min: 0, max: r?.question_count },
          ],
          onSave: async ({ points, correct }) => {
            await updateScore(id, points, correct);
            toast('Resultado atualizado. A alteração fica registrada na auditoria.', 'success');
            show();
          },
        });
      }
    } catch (err) { toastError(err); }
  });

  const DELETE = {
    user: { title: 'Excluir usuário', fn: deleteUser, ok: 'Usuário excluído.',
      message: 'O usuário e todos os pontos, resultados e histórico dele serão apagados. Quizzes e salas criados por ele passam para você. Não é possível desfazer.' },
    room: { title: 'Excluir partida', fn: deleteRoom, ok: 'Partida excluída.',
      message: 'A partida, os participantes, as respostas e os pontos dela no ranking serão apagados. Não é possível desfazer.' },
    score: { title: 'Excluir resultado', fn: deleteScore, ok: 'Resultado excluído.',
      message: 'Este resultado sai dos rankings e do histórico do usuário. Não é possível desfazer.' },
  };
  on(panel, 'click', '[data-del]', async (e, el) => {
    if (el.dataset.del === 'quiz') {
      const { ok, keepScores } = await confirmDeleteQuiz(el.dataset.title);
      if (!ok) return;
      return withLoading(el, async () => {
        try { await deleteQuiz(el.dataset.id, keepScores); toast('Quiz excluído.', 'success'); show(); } catch (err) { toastError(err); }
      });
    }
    const d = DELETE[el.dataset.del];
    const extra = el.dataset.title ? `"${el.dataset.title}": ` : '';
    if (!(await confirmDialog({ title: d.title, message: extra + d.message, confirmText: 'Excluir', danger: true }))) return;
    withLoading(el, async () => {
      try { await d.fn(el.dataset.id); toast(d.ok, 'success'); show(); } catch (err) { toastError(err); }
    });
  });

  show();
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'admin', title: 'Administração', roles: ['admin'] });
if (ctx) init(ctx);
