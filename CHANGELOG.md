# Changelog

## 1.0.0 — 2026-12-01

Initial public release of Rune for macOS 15+ (Apple Silicon).

### Prompts & Vault
- Local-first Markdown prompt vault stored in iCloud Drive, `~/Documents`, or any existing folder / Obsidian vault.
- Live template variables: single-line (`{{topic}}`), defaults (`{{topic:Swift}}`), multiline (`{{notes...}}`), choice pickers (`{{tone:Direct|Friendly|Formal}}`), and dynamic tokens (`{{clipboard}}`, `{{selection}}`, `{{today:iso}}`, `{{now}}`).
- Live-styled native Markdown editor and reader with split preview, variable tray, saved presets, folder organization, and `#tag` search.
- Bulk import from pasted text, Markdown, JSON, CSV, and `.runepack` bundles (with pre-import executable script warnings).

### Command Bar, Quick Capture & AI Destinations
- Global Command Bar shortcut and Quick Capture panel with keyboard-layout-aware Direct Paste (`TISCopyCurrentASCIICapableKeyboardLayoutInputSource` + transient pasteboard hygiene).
- Smart routing to Claude, ChatGPT, Codex, Cursor, Perplexity, Gemini, or custom web links and Mac apps.

### Agent Skills & Harness Integration
- Unified Skills manager across Claude, Codex, Cursor, and Gemini (`~/.agents/skills`), Claude Code auto-trigger load controls (`On`, `Name`, `Slash`, `Off`), skill profiles, and `skills.sh` browser with pre-install file & script inspection.
- `save-to-rune` companion skill v3, bundled `rune-cli` (`Rune.app/Contents/MacOS/rune-cli`), and built-in zero-dependency stdio MCP server (`rune-cli mcp`) with atomic `.rune/` metadata migration.

### Privacy & Updates
- Opt-in **Author pictures** (off by default), zero telemetry, Sparkle 2 automatic update support, and live FSEvents vault/skills watching.
