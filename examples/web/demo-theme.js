// The document owns this preference. The header also works if an app fails to start.
(() => {
  const key = 'zg-gui.demo.theme';
  const root = document.documentElement;
  const read = () => {
    try { return localStorage.getItem(key) === 'dark' ? 'dark' : 'light'; }
    catch { return root.dataset.theme || 'light'; }
  };
  const paint = theme => {
    root.dataset.theme = theme;
    const dark = theme === 'dark';
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', dark ? '#171a23' : '#f7f8fa');
    const button = document.querySelector('.theme-toggle');
    if (button) {
      button.textContent = dark ? 'Light theme' : 'Dark theme';
      button.setAttribute('aria-label', dark ? 'Use light theme' : 'Use dark theme');
    }
  };
  paint(read()); // Run in the head before styles load.
  document.addEventListener('DOMContentLoaded', () => paint(root.dataset.theme), { once: true });
  document.addEventListener('click', event => {
    if (!event.target.closest?.('.theme-toggle')) return;
    const theme = root.dataset.theme === 'dark' ? 'light' : 'dark';
    paint(theme);
    try { localStorage.setItem(key, theme); } catch { /* Local changes still work. */ }
  });
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) paint(read());
  });
  window.addEventListener('pageshow', event => {
    if (event.persisted) paint(read());
  });
})();
