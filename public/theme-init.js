(() => {
  let theme = 'dark';
  try { if (localStorage.getItem('deyli-theme') === 'light') theme = 'light'; } catch { /* Storage may be disabled. */ }
  document.documentElement.dataset.theme = theme;
  try {
    const accent = localStorage.getItem('deyli-accent');
    if (['pink', 'yellow', 'blue', 'orange', 'green', 'gray', 'white'].includes(accent)) document.documentElement.dataset.accent = accent;
  } catch { /* Storage may be disabled. */ }
  document.querySelector('meta[name="theme-color"]')?.setAttribute('content', theme === 'dark' ? '#101317' : '#f3f3ed');
})();
