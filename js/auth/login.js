/**
 * Tela de login: participante entra só com o nome; administrador entra com senha.
 */
import { isConfigured } from '../services/supabase.js';
import { getSession, signInWithName, signInAdmin, pageUrl } from '../services/auth.service.js';
import { $, getParam } from '../utils/dom.js';
import { toast, toastError, withLoading } from '../utils/ui.js';
import { brandHTML } from '../components/layout.js';

const nameForm = $('#name-form');
const adminForm = $('#admin-form');

$('#brand-slot').innerHTML = brandHTML();

const REASONS = {
  inactive: 'Seu acesso está desativado. Procure um administrador.',
  noprofile: 'Seu perfil não foi encontrado. Entre novamente.',
};

function nextTarget() {
  const next = getParam('next');
  // Só aceita páginas locais simples (evita open redirect)
  return next && /^[a-z0-9-]+\.html(\?[\w=&%-]*)?$/i.test(next) ? next : 'dashboard.html';
}

function showForm(which) {
  nameForm.hidden = which !== 'name';
  adminForm.hidden = which !== 'admin';
  (which === 'name' ? $('#name') : $('#password')).focus();
}

function shake(form) {
  form.classList.add('shake');
  setTimeout(() => form.classList.remove('shake'), 500);
}

async function init() {
  if (!isConfigured) {
    $('#config-warning').hidden = false;
    nameForm.querySelectorAll('button').forEach((b) => { b.disabled = true; });
    return;
  }
  const reason = getParam('reason');
  if (REASONS[reason]) {
    $('#reason-msg').textContent = REASONS[reason];
    $('#reason-msg').hidden = false;
  }
  try {
    const session = await getSession();
    if (session && !reason && !getParam('admin')) window.location.replace(pageUrl(nextTarget()));
  } catch { /* segue para o login */ }
  if (getParam('admin')) showForm('admin');
}

nameForm.addEventListener('submit', (e) => {
  e.preventDefault();
  const btn = nameForm.querySelector('button[type=submit]');
  withLoading(btn, async () => {
    try {
      await signInWithName($('#name').value);
      toast('Bem-vindo!', 'success');
      window.location.replace(pageUrl(nextTarget()));
    } catch (err) {
      toastError(err);
      shake(nameForm);
    }
  });
});

adminForm.addEventListener('submit', (e) => {
  e.preventDefault();
  const btn = adminForm.querySelector('button[type=submit]');
  withLoading(btn, async () => {
    try {
      await signInAdmin($('#password').value);
      window.location.replace(pageUrl(nextTarget()));
    } catch (err) {
      $('#password').value = '';
      toastError(err);
      shake(adminForm);
    }
  });
});

$('#show-admin').addEventListener('click', () => showForm('admin'));
$('#show-name').addEventListener('click', () => showForm('name'));

init();
