/**
 * Editor de quizzes.
 * - Lista de perguntas com reordenação (arrastar e soltar ou setas)
 * - Tipos: múltipla escolha, verdadeiro/falso, pergunta com imagem
 * - Tempo, pontuação, resposta correta, imagens, capa, prévia
 * - Salvar rascunho / publicar (validação também no servidor via save_quiz)
 */
import { bootPage } from '../components/layout.js';
import { icon, ANSWER_LETTERS } from '../components/icons.js';
import { coverHTML } from '../components/quiz-card.js';
import { can, pageUrl } from '../services/auth.service.js';
import {
  getQuizForEditor, saveQuiz, setQuizStatus, TIME_OPTIONS, POINT_OPTIONS, QUESTION_TYPES, STATUS_LABEL,
} from '../services/quiz.service.js';
import { uploadImage } from '../services/storage.service.js';
import { esc, safeUrl, $, on, getParam } from '../utils/dom.js';
import { toast, toastError, withLoading, openModal, loadingBlock, errorState, confirmDialog } from '../utils/ui.js';


const newQuestion = (type = 'multiple_choice') => ({
  id: null,
  type,
  prompt: '',
  image_url: '',
  time_limit: 20,
  points: 1000,
  correct_index: null,
  alternatives: type === 'true_false'
    ? [{ id: null, text: 'Verdadeiro' }, { id: null, text: 'Falso' }]
    : [{ id: null, text: '' }, { id: null, text: '' }, { id: null, text: '' }, { id: null, text: '' }],
});

async function init({ profile, main }) {
  let quiz = {
    id: getParam('id'), title: '', description: '', cover_url: '', allow_review: true, status: 'draft',
    questions: [newQuestion()],
  };
  let current = 0;
  let dirty = false;
  let dragFrom = null;

  window.addEventListener('beforeunload', (e) => { if (dirty) { e.preventDefault(); e.returnValue = ''; } });
  const markDirty = () => { dirty = true; $('#save-state') && ($('#save-state').textContent = 'Alterações não salvas'); };

  async function load() {
    if (!quiz.id) return render();
    main.innerHTML = loadingBlock('Carregando quiz...');
    try {
      const data = await getQuizForEditor(quiz.id);
      if (!can.editQuiz(profile, data)) throw new Error('Você não pode editar este quiz.');
      quiz = {
        ...data,
        cover_url: data.cover_url || '',
        questions: data.questions.length ? data.questions.map((q) => ({ ...q, image_url: q.image_url || '' })) : [newQuestion()],
      };
      current = Math.min(current, quiz.questions.length - 1);
      dirty = false;
      render();
      // veio do botão "Trocar capa" do card: já abre as configurações com a capa
      if (getParam('capa')) openSettings();
    } catch (e) {
      main.innerHTML = errorState(e.message);
      main.querySelector('[data-action=retry]').onclick = load;
    }
  }

  /* ---------------------------- Renderização ---------------------------- */
  function render() {
    main.classList.add('editor-page');
    main.innerHTML = `
      <div class="editor-header card">
        <div class="editor-title-wrap">
          <input id="quiz-title" class="input title-input" maxlength="120" placeholder="Título do quiz" value="${esc(quiz.title)}" aria-label="Título do quiz">
          <div class="row small">
            <span class="badge badge-${esc(quiz.status)}">${esc(STATUS_LABEL[quiz.status])}</span>
            <span class="muted" id="save-state">${quiz.id ? 'Tudo salvo' : 'Novo quiz'}</span>
          </div>
        </div>
        <div class="row">
          <button class="btn btn-ghost" data-act="settings">${icon('settings', 18)} Configurações</button>
          <button class="btn btn-ghost" data-act="preview">${icon('eye', 18)} Prévia</button>
          <button class="btn ${quiz.status === 'published' ? 'btn-primary' : 'btn-secondary'}" data-act="save" data-loading-text="Salvando...">${quiz.status === 'draft' ? 'Salvar rascunho' : 'Salvar alterações'}</button>
          ${quiz.status !== 'published' ? `<button class="btn btn-primary" data-act="publish" data-loading-text="Publicando...">${icon('upload', 18)} Publicar</button>` : ''}
        </div>
      </div>

      <div class="editor-layout">
        <aside class="q-list card" aria-label="Perguntas">
          <div class="row-between"><strong>Perguntas (${quiz.questions.length})</strong></div>
          <ol class="q-items" id="q-items">${quiz.questions.map(thumbHTML).join('')}</ol>
          <div class="add-q">
            <button class="btn btn-primary btn-block btn-sm" data-act="add" data-type="multiple_choice">${icon('plus', 16)} Múltipla escolha</button>
            <div class="row" style="gap:8px">
              <button class="btn btn-secondary btn-sm grow" data-act="add" data-type="true_false">V ou F</button>
              <button class="btn btn-secondary btn-sm grow" data-act="add" data-type="image">${icon('image', 16)} Imagem</button>
            </div>
          </div>
        </aside>
        <section class="q-editor" id="q-editor">${editorHTML()}</section>
        <aside class="q-settings card" id="q-settings">${settingsHTML()}</aside>
      </div>`;
  }

  function thumbHTML(q, i) {
    const issues = questionIssues(q).length;
    return `<li class="q-item ${i === current ? 'active' : ''}" draggable="true" data-index="${i}">
      <span class="q-grip" aria-hidden="true">${icon('grip', 16)}</span>
      <button class="q-item-main" data-act="select" data-index="${i}">
        <span class="q-num">${i + 1}</span>
        <span class="q-item-text">${esc(q.prompt || 'Pergunta sem enunciado')}</span>
        <span class="q-item-meta">${esc(QUESTION_TYPES[q.type])} · ${q.time_limit}s ${issues ? `<span class="warn-dot" title="Pendências">!</span>` : ''}</span>
      </button>
      <div class="q-item-tools">
        <button class="icon-btn" data-act="up" data-index="${i}" aria-label="Mover para cima" ${i === 0 ? 'disabled' : ''}>${icon('chevron-up', 16)}</button>
        <button class="icon-btn" data-act="down" data-index="${i}" aria-label="Mover para baixo" ${i === quiz.questions.length - 1 ? 'disabled' : ''}>${icon('chevron-down', 16)}</button>
        <button class="icon-btn" data-act="dup" data-index="${i}" aria-label="Duplicar pergunta">${icon('copy', 16)}</button>
        <button class="icon-btn danger" data-act="remove" data-index="${i}" aria-label="Excluir pergunta">${icon('trash', 16)}</button>
      </div>
    </li>`;
  }

  function editorHTML() {
    const q = quiz.questions[current];
    if (!q) return '';
    const tf = q.type === 'true_false';
    const img = q.image_url ? safeUrl(q.image_url) : '';
    return `
      <div class="card q-canvas">
        <div class="row-between">
          <span class="badge badge-brand">Pergunta ${current + 1} de ${quiz.questions.length}</span>
          <span class="muted small">${esc(QUESTION_TYPES[q.type])}</span>
        </div>
        <textarea id="q-prompt" class="input prompt-input" maxlength="300" rows="2"
          placeholder="Digite a pergunta aqui">${esc(q.prompt)}</textarea>
        <div class="hint right" id="prompt-count">${q.prompt.length}/300</div>

        <div class="image-drop ${img ? 'has-image' : ''} ${q.type === 'image' ? 'required' : ''}">
          ${img
            ? `<img src="${img}" alt="Imagem da pergunta"><div class="image-tools">
                 <label class="btn btn-secondary btn-sm">${icon('refresh', 16)} Trocar<input type="file" accept="image/*" data-upload="question" hidden></label>
                 <button class="btn btn-danger btn-sm" data-act="remove-image">${icon('trash', 16)} Remover</button></div>`
            : `<label class="image-placeholder">${icon('image', 32)}
                 <span><strong>Adicionar imagem</strong>${q.type === 'image' ? ' (obrigatória)' : ' (opcional)'}</span>
                 <span class="hint">PNG, JPG, WEBP ou GIF até 5 MB</span>
                 <input type="file" accept="image/*" data-upload="question" hidden></label>`}
        </div>

        <div class="alts-grid">
          ${q.alternatives.map((a, i) => `
            <div class="alt-edit ans-${i} ${q.correct_index === i ? 'is-correct' : ''}">
              <span class="alt-shape">${icon(`shape-${i}`, 22)}</span>
              ${tf
                ? `<span class="alt-fixed">${esc(a.text)}</span>`
                : `<input class="alt-input" data-alt="${i}" maxlength="120" placeholder="Alternativa ${ANSWER_LETTERS[i]}${i < 2 ? '' : ' (opcional)'}" value="${esc(a.text)}">`}
              <button class="correct-toggle" data-act="correct" data-index="${i}" role="radio"
                aria-checked="${q.correct_index === i}" aria-label="Marcar como correta" title="Marcar como correta">${icon('check', 18)}</button>
              ${!tf && q.alternatives.length > 2 ? `<button class="alt-remove" data-act="remove-alt" data-index="${i}" aria-label="Remover alternativa">${icon('x', 14)}</button>` : ''}
            </div>`).join('')}
        </div>
        ${!tf && q.alternatives.length < 6 ? `<button class="btn btn-ghost btn-sm mt-1" data-act="add-alt">${icon('plus', 16)} Adicionar alternativa</button>` : ''}
        <div id="q-issues">${issuesHTML(q)}</div>
      </div>`;
  }

  function settingsHTML() {
    const q = quiz.questions[current];
    if (!q) return '';
    return `
      <div class="field"><label for="q-type">Tipo de pergunta</label>
        <select id="q-type" class="select">${Object.entries(QUESTION_TYPES).map(([v, l]) => `<option value="${v}" ${q.type === v ? 'selected' : ''}>${l}</option>`).join('')}</select></div>
      <div class="field"><label>${icon('clock', 16)} Tempo para responder</label>
        <div class="chip-group">${TIME_OPTIONS.map((t) => `<button class="chip ${q.time_limit === t ? 'active' : ''}" data-act="time" data-value="${t}">${t}s</button>`).join('')}</div></div>
      <div class="field"><label for="q-points">${icon('star', 16)} Pontuação</label>
        <select id="q-points" class="select">${POINT_OPTIONS.map((p) => `<option value="${p.value}" ${q.points === p.value ? 'selected' : ''}>${p.label}</option>`).join('')}
        ${POINT_OPTIONS.some((p) => p.value === q.points) ? '' : `<option value="${q.points}" selected>${q.points}</option>`}</select>
        <span class="hint">Respostas corretas mais rápidas ganham mais pontos (até 50% de redução no último segundo).</span></div>`;
  }

  function questionIssues(q) {
    const issues = [];
    if (!q.prompt.trim()) issues.push('Escreva o enunciado.');
    if (q.type === 'image' && !q.image_url) issues.push('Adicione a imagem da pergunta.');
    const filled = q.alternatives.filter((a) => a.text.trim()).length;
    if (filled < q.alternatives.length) issues.push('Preencha ou remova as alternativas vazias.');
    if (q.alternatives.length < 2) issues.push('Crie pelo menos 2 alternativas.');
    if (q.correct_index == null || !q.alternatives[q.correct_index]) issues.push('Marque a resposta correta.');
    return issues;
  }

  const issuesHTML = (q) => {
    const issues = questionIssues(q);
    return issues.length
      ? `<ul class="issues">${issues.map((i) => `<li>${icon('alert', 14)} ${esc(i)}</li>`).join('')}</ul>`
      : `<p class="ok-line">${icon('check', 16)} Pergunta pronta</p>`;
  };

  /** Atualiza partes leves sem perder foco do campo em edição */
  function refreshSide() {
    $('#q-items').innerHTML = quiz.questions.map(thumbHTML).join('');
    $('#q-issues').innerHTML = issuesHTML(quiz.questions[current]);
  }
  function refreshAll() {
    $('#q-items').innerHTML = quiz.questions.map(thumbHTML).join('');
    $('#q-editor').innerHTML = editorHTML();
    $('#q-settings').innerHTML = settingsHTML();
    main.querySelector('.q-list strong').textContent = `Perguntas (${quiz.questions.length})`;
  }

  /* ------------------------------ Eventos ------------------------------- */
  on(main, 'input', '#quiz-title', (e) => { quiz.title = e.target.value; markDirty(); });
  on(main, 'input', '#q-prompt', (e) => {
    quiz.questions[current].prompt = e.target.value;
    $('#prompt-count').textContent = `${e.target.value.length}/300`;
    markDirty(); refreshSide();
  });
  on(main, 'input', '.alt-input', (e, el) => {
    quiz.questions[current].alternatives[Number(el.dataset.alt)].text = el.value;
    markDirty(); refreshSide();
  });
  on(main, 'change', '#q-type', (e) => changeType(e.target.value));
  on(main, 'change', '#q-points', (e) => { quiz.questions[current].points = Number(e.target.value); markDirty(); });
  on(main, 'change', '[data-upload=question]', (e) => handleUpload(e.target, (url) => { quiz.questions[current].image_url = url; }));

  on(main, 'click', '[data-act]', async (e, el) => {
    const act = el.dataset.act;
    const idx = Number(el.dataset.index);
    const qs = quiz.questions;
    switch (act) {
      case 'select': current = idx; refreshAll(); break;
      case 'add':
        qs.push(newQuestion(el.dataset.type));
        current = qs.length - 1; markDirty(); refreshAll();
        $('#q-prompt')?.focus();
        break;
      case 'dup': {
        const copy = structuredClone(qs[idx]);
        copy.id = null; copy.alternatives.forEach((a) => { a.id = null; });
        qs.splice(idx + 1, 0, copy); current = idx + 1; markDirty(); refreshAll();
        break;
      }
      case 'remove':
        if (qs.length === 1) return toast('O quiz precisa ter ao menos uma pergunta.', 'warning');
        if (!(await confirmDialog({ title: 'Excluir pergunta', message: `Excluir a pergunta ${idx + 1}?`, confirmText: 'Excluir', danger: true }))) return;
        qs.splice(idx, 1); current = Math.min(current, qs.length - 1); markDirty(); refreshAll();
        break;
      case 'up': case 'down': {
        const to = act === 'up' ? idx - 1 : idx + 1;
        move(idx, to);
        break;
      }
      case 'correct': qs[current].correct_index = idx; markDirty(); $('#q-editor').innerHTML = editorHTML(); refreshSide(); break;
      case 'add-alt': qs[current].alternatives.push({ id: null, text: '' }); markDirty(); $('#q-editor').innerHTML = editorHTML(); refreshSide(); break;
      case 'remove-alt': {
        const q = qs[current];
        q.alternatives.splice(idx, 1);
        if (q.correct_index === idx) q.correct_index = null;
        else if (q.correct_index > idx) q.correct_index -= 1;
        markDirty(); $('#q-editor').innerHTML = editorHTML(); refreshSide();
        break;
      }
      case 'remove-image': qs[current].image_url = ''; markDirty(); $('#q-editor').innerHTML = editorHTML(); refreshSide(); break;
      case 'time':
        qs[current].time_limit = Number(el.dataset.value); markDirty();
        $('#q-settings').innerHTML = settingsHTML(); refreshSide();
        break;
      case 'settings': openSettings(); break;
      case 'preview': openPreview(); break;
      case 'save': withLoading(el, () => save(false)); break;
      case 'publish': withLoading(el, () => save(true)); break;
      default: break;
    }
  });

  // Arrastar e soltar na lista de perguntas
  on(main, 'dragstart', '.q-item', (e, el) => { dragFrom = Number(el.dataset.index); el.classList.add('dragging'); e.dataTransfer.effectAllowed = 'move'; });
  on(main, 'dragend', '.q-item', (e, el) => el.classList.remove('dragging'));
  on(main, 'dragover', '.q-item', (e, el) => { e.preventDefault(); el.classList.add('drop-target'); });
  on(main, 'dragleave', '.q-item', (e, el) => el.classList.remove('drop-target'));
  on(main, 'drop', '.q-item', (e, el) => {
    e.preventDefault();
    const to = Number(el.dataset.index);
    if (dragFrom != null && dragFrom !== to) move(dragFrom, to);
    dragFrom = null;
  });

  function move(from, to) {
    const qs = quiz.questions;
    if (to < 0 || to >= qs.length) return;
    const [item] = qs.splice(from, 1);
    qs.splice(to, 0, item);
    if (current === from) current = to;
    else if (from < current && to >= current) current -= 1;
    else if (from > current && to <= current) current += 1;
    markDirty(); refreshAll();
  }

  function changeType(type) {
    const q = quiz.questions[current];
    if (type === 'true_false' && q.type !== 'true_false') {
      q.alternatives = [{ id: q.alternatives[0]?.id ?? null, text: 'Verdadeiro' }, { id: q.alternatives[1]?.id ?? null, text: 'Falso' }];
      if (q.correct_index > 1) q.correct_index = null;
    } else if (type !== 'true_false' && q.type === 'true_false') {
      q.alternatives.push({ id: null, text: '' }, { id: null, text: '' });
    }
    q.type = type;
    markDirty(); refreshAll();
  }

  async function handleUpload(input, apply) {
    const file = input.files?.[0];
    if (!file) return;
    const box = input.closest('.image-drop, .cover-drop');
    box?.classList.add('uploading');
    try {
      const url = await uploadImage('quiz-media', file, profile.id, 5);
      apply(url);
      markDirty();
      toast('Imagem enviada.', 'success');
    } catch (e) {
      toastError(e);
    } finally {
      box?.classList.remove('uploading');
      $('#q-editor').innerHTML = editorHTML();
      refreshSide();
    }
  }

  /* ----------------------- Configurações do quiz ------------------------ */
  function openSettings() {
    const { el, close } = openModal({
      title: 'Configurações do quiz',
      size: 'lg',
      body: `
        <div class="stack">
          <div class="field"><label for="s-desc">Descrição</label>
            <textarea id="s-desc" class="textarea" maxlength="1000" placeholder="Sobre o que é este quiz?">${esc(quiz.description)}</textarea></div>
          <div class="field"><label>Capa</label>
            <div class="cover-drop">${coverHTML({ id: quiz.id || 'novo', cover_url: quiz.cover_url }, 'quiz-cover')}
              <div class="row mt-1">
                <label class="btn btn-secondary btn-sm">${icon('upload', 16)} Enviar capa<input type="file" accept="image/*" id="s-cover" hidden></label>
                ${quiz.cover_url ? `<button class="btn btn-ghost btn-sm" id="s-cover-remove">${icon('trash', 16)} Remover capa</button>` : ''}
              </div></div></div>
          <label class="switch"><input type="checkbox" id="s-review" ${quiz.allow_review ? 'checked' : ''}> Permitir revisão das respostas no modo individual</label>
        </div>`,
      actions: '<button class="btn btn-primary" data-close>Concluir</button>',
    });
    el.querySelector('#s-desc').addEventListener('input', (e) => { quiz.description = e.target.value; markDirty(); });
    el.querySelector('#s-review').addEventListener('change', (e) => { quiz.allow_review = e.target.checked; markDirty(); });
    el.querySelector('#s-cover-remove')?.addEventListener('click', () => { quiz.cover_url = ''; markDirty(); close(); openSettings(); });
    el.querySelector('#s-cover').addEventListener('change', async (e) => {
      const file = e.target.files?.[0];
      if (!file) return;
      try {
        quiz.cover_url = await uploadImage('quiz-media', file, profile.id, 5);
        markDirty(); toast('Capa atualizada.', 'success'); close(); openSettings();
      } catch (err) { toastError(err); }
    });
  }

  /* ------------------------------- Prévia ------------------------------- */
  function openPreview() {
    let i = current;
    const { el } = openModal({ title: 'Prévia', size: 'lg', body: '<div id="pv"></div>' });
    const draw = () => {
      const q = quiz.questions[i];
      const img = q.image_url ? safeUrl(q.image_url) : '';
      el.querySelector('#pv').innerHTML = `
        <div class="preview-stage">
          <div class="row-between small muted"><span>Pergunta ${i + 1} de ${quiz.questions.length}</span><span>${icon('clock', 14)} ${q.time_limit}s · ${q.points} pts</span></div>
          <h2 class="preview-q">${esc(q.prompt || 'Pergunta sem enunciado')}</h2>
          ${img ? `<img class="preview-img" src="${img}" alt="">` : ''}
          <div class="answer-grid">${q.alternatives.map((a, k) => `
            <div class="answer-btn ans-${k} ${q.correct_index === k ? 'is-correct-preview' : ''}">
              <span class="ans-shape">${icon(`shape-${k}`, 26)}</span><span>${esc(a.text || '—')}</span>
              ${q.correct_index === k ? `<span class="ans-check">${icon('check', 18)}</span>` : ''}</div>`).join('')}</div>
          <div class="row-between mt-2">
            <button class="btn btn-secondary btn-sm" data-pv="-1" ${i === 0 ? 'disabled' : ''}>${icon('chevron-left', 16)} Anterior</button>
            <button class="btn btn-secondary btn-sm" data-pv="1" ${i === quiz.questions.length - 1 ? 'disabled' : ''}>Próxima ${icon('chevron-right', 16)}</button>
          </div>
        </div>`;
    };
    el.addEventListener('click', (e) => {
      const b = e.target.closest('[data-pv]');
      if (b) { i += Number(b.dataset.pv); draw(); }
    });
    draw();
  }

  /* ------------------------------ Salvar -------------------------------- */
  function payload() {
    return {
      id: quiz.id || null,
      title: quiz.title.trim(),
      description: quiz.description.trim(),
      cover_url: quiz.cover_url || null,
      allow_review: quiz.allow_review,
      questions: quiz.questions.map((q) => ({
        id: q.id || null,
        type: q.type,
        prompt: q.prompt.trim(),
        image_url: q.image_url || null,
        time_limit: q.time_limit,
        points: q.points,
        correct_index: q.correct_index,
        alternatives: q.alternatives.map((a) => ({ id: a.id || null, text: a.text.trim() })),
      })),
    };
  }

  async function save(publish) {
    if (quiz.title.trim().length < 3) {
      toast('Dê um título ao quiz (mínimo 3 caracteres).', 'warning');
      $('#quiz-title').focus();
      return;
    }
    const firstBad = quiz.questions.findIndex((q) => questionIssues(q).length);
    if (firstBad >= 0) {
      current = firstBad; refreshAll();
      toast(`A pergunta ${firstBad + 1} tem pendências.`, 'warning');
      return;
    }
    try {
      const id = await saveQuiz(payload());
      const isNew = !quiz.id;
      quiz.id = id;
      if (publish && quiz.status !== 'published') await setQuizStatus(id, 'published');
      dirty = false;
      if (isNew) history.replaceState(null, '', pageUrl('editor-quiz.html', { id }));
      toast(publish ? 'Quiz publicado!' : 'Alterações salvas.', 'success');
      await load(); // recarrega com ids definitivos do servidor
    } catch (e) {
      toastError(e);
    }
  }

  load();
}

// Inicialização (no fim do módulo para que todas as constantes já existam)
const ctx = await bootPage({ active: 'editor', title: 'Editor de quiz', roles: ['admin', 'presenter'] });
if (ctx) init(ctx);
