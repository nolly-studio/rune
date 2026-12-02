(function () {
  const STORAGE_KEY = "rune-site-theme";
  const root = document.documentElement;

  function preferredTheme() {
    try {
      const saved = localStorage.getItem(STORAGE_KEY);
      if (saved === "light" || saved === "dark") return saved;
    } catch (_) {}
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches
      ? "dark"
      : "light";
  }

  function applyTheme(theme, persist) {
    root.dataset.theme = theme;
    if (persist) {
      try {
        localStorage.setItem(STORAGE_KEY, theme);
      } catch (_) {}
    }
    const btn = document.getElementById("theme-toggle");
    if (btn) {
      const next = theme === "dark" ? "light" : "dark";
      btn.setAttribute("aria-label", `Switch to ${next} mode`);
      btn.setAttribute("title", `Switch to ${next} mode`);
    }
  }

  // Apply immediately on parse to avoid any light/dark flash
  applyTheme(preferredTheme(), false);

  // Follow OS changes unless user picked an explicit override
  if (window.matchMedia) {
    window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", (e) => {
      try {
        if (localStorage.getItem(STORAGE_KEY)) return;
      } catch (_) {}
      applyTheme(e.matches ? "dark" : "light", false);
    });
  }

  document.addEventListener("DOMContentLoaded", () => {
    applyTheme(root.dataset.theme || preferredTheme(), false);
    const btn = document.getElementById("theme-toggle");
    if (btn) {
      btn.addEventListener("click", () => {
        const next = root.dataset.theme === "dark" ? "light" : "dark";
        applyTheme(next, true);
      });
    }
  });
})();
