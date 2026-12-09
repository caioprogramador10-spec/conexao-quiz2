/* Script clássico (não-módulo) carregado no <head> para aplicar o tema salvo
   antes da renderização, evitando "flash" de tema errado. */
(function () {
  try {
    var t = localStorage.getItem('cq-theme');
    if (!t) t = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
    document.documentElement.setAttribute('data-theme', t);
  } catch (e) {
    document.documentElement.setAttribute('data-theme', 'dark');
  }
})();
