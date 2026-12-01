(() => {
  const root = document.documentElement;
  const preference = window.matchMedia('(prefers-color-scheme: dark)');
  const key = 'just-a-tv-remote-theme';
  let saved;
  try { saved = localStorage.getItem(key); } catch {}
  let selected = saved === 'dark' || saved === 'light' ? saved : null;
  const systemTheme = () => preference.matches ? 'dark' : 'light';
  const apply = (theme) => {
    root.dataset.theme = theme;
    const toggle = document.getElementById('theme');
    if (!toggle) return;
    const label = `Switch to ${theme === 'dark' ? 'light' : 'dark'} theme`;
    toggle.textContent = theme === 'dark' ? '☀' : '☾';
    toggle.setAttribute('aria-label', label);
    toggle.title = label;
  };
  apply(selected ?? systemTheme());
  document.addEventListener('DOMContentLoaded', () => {
    apply(selected ?? systemTheme());
    document.getElementById('theme').addEventListener('click', () => {
      selected = root.dataset.theme === 'dark' ? 'light' : 'dark';
      try { localStorage.setItem(key, selected); } catch {}
      apply(selected);
    });
  });
  preference.addEventListener('change', () => { if (!selected) apply(systemTheme()); });
})();
