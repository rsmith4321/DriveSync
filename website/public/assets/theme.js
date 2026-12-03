(() => {
  const root = document.documentElement;
  const preference = window.matchMedia('(prefers-color-scheme: dark)');
  const key = 'shootcal-backup-theme';
  let saved;

  try {
    saved = localStorage.getItem(key);
  } catch {
    // Some browsing modes block storage. The current tab can still change theme.
  }

  function setTheme(dark) {
    root.dataset.theme = dark ? 'dark' : 'light';
    document.querySelectorAll('[data-theme-toggle]').forEach(button => {
      button.setAttribute('aria-pressed', String(dark));
    });
  }

  setTheme(saved === 'dark' || (saved !== 'light' && preference.matches));

  document.addEventListener('DOMContentLoaded', () => {
    setTheme(root.dataset.theme === 'dark');
    document.querySelectorAll('[data-theme-toggle]').forEach(button => {
      button.hidden = false;
      button.addEventListener('click', () => {
        setTheme(root.dataset.theme !== 'dark');
        saved = root.dataset.theme;
        try { localStorage.setItem(key, saved); } catch {}
      });
    });
  });

  preference.addEventListener('change', event => {
    if (saved !== 'dark' && saved !== 'light') setTheme(event.matches);
  });
})();
