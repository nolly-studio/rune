# Changelog

## 1.1.1 — 2026-12-02

### App-Wide Performance & Scrolling Overhaul
- **Virtualized Prompts Library**: Replaced the Prompts list container with a native AppKit-backed virtualized scroll view featuring O(log N) visible-range lookup, O(1) recycled row hosting, scroll-paused viewport hover tracking, and 100% lazy right-click context menus.
- **Precomputed Prompt Metadata & Search**: Cached parsed variables, attribution sources, avatar URLs, and pre-lowercased search indices on `PromptItem`; upgraded search with UTF-8 `memmem` matching and O(N·K) top-5 selection in the Command Bar.
- **Zero-Allocation Date Coding & Memoized State**: Replaced per-record `ISO8601DateFormatter` allocations with a zero-allocation RFC3339 parser (~195× faster `usage.json` decoding), cached relative row date labels, moved `SourceAvatarStore` onto `NSCache`, and memoized `AppModel` derived collections behind fine-grained revision counters.
- **Incremental Vault I/O**: Added `(mtime, size, inode)` vault file read caching, O(1) in-memory updates for prompt CRUD/batch actions, and off-MainActor disk reloads, usage persistence, and skill health audits.
- **Smoother Markdown Editing & Reading**: Cached editor fonts, paragraph styles, and list regexes, added fast single-line highlighting with debounced full passes for large documents, added block parse caching and `LazyVStack` to the Markdown reader, and debounced live word/variable/split-preview analysis while typing.

## 1.1.0 — 2026-12-02

### Unified MCP Server Manager & Profiles
- Unified MCP library inspecting and managing servers across Claude Desktop, Claude Code, Cursor, Codex, and Gemini from one view.
- Add, edit, and toggle MCP servers per harness with atomic JSON updates, comment-preserving Codex TOML patching, and live estimated token-load readouts.
- Extended Skill Profiles to optionally snapshot and switch MCP server enabled states alongside skill modes.

### Skill Health & Trigger Overlap Audit
- Local `SkillHealthAuditor` detecting broken symlinks, frontmatter errors, overlapping skill triggers, bloated or weak descriptions, orphan overrides, unlinked canonical skills, and executable scripts.
- Inline Skills library audit banner and dedicated Audit sheet with severity filtering and one-click safe autofixes.

### Secondary & Team Git Vaults
- Mount additional local folders or Git-backed team repositories as read-only or read-write secondary vaults alongside your primary vault.
- Safe Git sync (clone, fast-forward pull, and dirty/diverged status checks), vault filter pills and source badges, read-only edit guards, and automatic discovery of team skills inside mounted vaults.

### Shareable `.runepack` v2 Setup Bundles
- Export complete team or workflow setups into `.runepack` v2 bundles combining a Skill Profile, skills, prompts, and MCP server templates with automatic secret redaction.
- Selective Setup Bundle import preview with conflict handling, secret-placeholder prompts, and pre-import executable script warnings.

### CLI, MCP Server & Companion Skill v4
- Expanded `rune-cli` with `profile`, `skills mode/link/audit`, `mcp list/toggle`, `vault list/sync`, and `pack export-profile` commands.
- Added 10 new stdio MCP tools (`rune_list_profiles`, `rune_apply_profile`, `rune_save_profile`, `rune_set_skill_mode`, `rune_link_skill`, `rune_audit_skills`, `rune_list_mcps`, `rune_toggle_mcp`, `rune_list_vaults`, `rune_sync_vault`) plus `save-to-rune` companion skill v4.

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
