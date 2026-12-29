// The document owns this preference. The header also works if an app fails to start.
(() => {
  const { key, initial, choices } = JSON.parse(document.currentScript.dataset.preference);
  const scheme = value => Object.hasOwn(choices, value) ? value : initial;
  const root = document.documentElement;
  const read = () => {
    try { return scheme(localStorage.getItem(key)); }
    catch { return scheme(root.dataset.theme); }
  };
  const paint = theme => {
    root.dataset.theme = theme;
    const view = choices[theme];
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', view.color);
    const button = document.querySelector('.theme-toggle');
    if (button) {
      button.textContent = view.label;
      button.setAttribute('aria-label', view.aria);
    }
  };
  paint(read()); // Run in the head before styles load.
  document.addEventListener('DOMContentLoaded', () => paint(scheme(root.dataset.theme)), { once: true });
  document.addEventListener('click', event => {
    if (!event.target.closest?.('.theme-toggle')) return;
    const theme = choices[scheme(root.dataset.theme)].next;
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
