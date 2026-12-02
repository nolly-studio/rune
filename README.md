# Rune

A fast, local-first macOS app for your AI prompts and agent skills.

- **Website:** https://rune-app.dev-744.workers.dev
- **Releases & Issues:** https://github.com/nolly-studio/rune
- **Sparkle Appcast:** https://rune-app.dev-744.workers.dev/appcast.xml

## Highlights

- **Plain Markdown prompt vault:** Store prompts in iCloud Drive, `~/Documents`, or an existing Obsidian vault. Variables support single-line (`{{topic}}`), defaults (`{{topic:Swift}}`), multiline (`{{notes...}}`), choices (`{{tone:Direct|Friendly|Formal}}`), and dynamic tokens (`{{clipboard}}`, `{{selection}}`, `{{today:iso}}`, `{{now}}`).
- **Command Bar & Direct Paste:** Press your global shortcut from any app to search prompts, fill variables, paste straight into your active app (via macOS Accessibility), or route directly to Claude, ChatGPT, Codex, Cursor, Perplexity, Gemini, or custom links/apps.
- **Agent Skills manager:** Inspect, toggle Claude Code auto-trigger modes (`On`, `Name`, `Slash`, `Off`), save skill profiles, link skills across Claude, Codex, Cursor, and Gemini, and browse `skills.sh` with pre-install file & script inspection.
- **Harness integration (Companion Skill + bundled CLI + MCP):** Install the `save-to-rune` companion skill or connect `Rune.app/Contents/MacOS/rune-cli mcp` so Claude, Codex, Cursor, and Gemini can save, search, tag, move, and organize prompts while keeping `.rune/` usage history, variable presets, and folder defaults synchronized.
- **Local-first privacy:** Nothing leaves your Mac by default. Network requests happen only when you explicitly browse `skills.sh`, check for updates, or enable opt-in Author pictures in Settings.

## Requirements

- macOS 15.0 or later (Apple Silicon)

## Building from Source

```bash
# Run unit tests
./Scripts/test.sh

# Build release Rune.app (includes bundled CLI at Contents/MacOS/rune-cli)
./Scripts/build-app.sh release

# Test first-run experience in an isolated sandboxed home folder
./Scripts/new-user.sh
```

## Bundled CLI & MCP Server

```bash
RUNE="/Applications/Rune.app/Contents/MacOS/rune-cli"

"$RUNE" list
"$RUNE" search "review" --json
"$RUNE" stats
"$RUNE" tag "Engineering/arch-review.md" --add engineering,review
"$RUNE" move "Inbox/draft.md" --to "Engineering"
"$RUNE" folder rename "Old" "New"

# Start stdio MCP server for Claude Desktop / Cursor / MCP clients
"$RUNE" mcp
```

## Signing, Notarizing & Releasing

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_KEYCHAIN_PROFILE="rune-notary" \
RUNE_VERSION="1.0.0" \
  ./Scripts/release.sh
```

Then publish the signed DMG to GitHub Releases and update the Cloudflare-hosted Sparkle appcast:

```bash
.build/artifacts/sparkle/Sparkle/bin/generate_appcast \
  --download-url-prefix "https://github.com/nolly-studio/rune/releases/download/v1.0.0/" \
  -o site/public/appcast.xml build/
(cd site && cf deploy ./public)
```

## License

MIT — see [LICENSE](LICENSE).
