import Foundation

/// The skill Rune installs into other AI apps so they can write prompts and skills back into Rune.
/// Rune only needs to watch the folders: the skill is plain instructions plus the vault's location.
public enum RuneCompanionSkill {
    public static let slug = "save-to-rune"
    /// Identifies a SKILL.md that Rune wrote, so a user's own skill with the same name is never replaced.
    public static let marker = "<!-- rune-companion-skill -->"
    public static let vaultReferencePath = "references/vault.md"
    /// Raised whenever the instructions change, so an installed copy is rewritten once and a user's later
    /// edits to it survive until the next change. Copies written before versions existed count as 1.
    public static let version = 4
    private static let versionPrefix = "<!-- rune-companion-skill-version: "

    public static let summary = "Save, find, tag, and organize prompts or agent skills in the user's Rune library. "
        + "Use when the user mentions Rune and wants to save, capture, create, update, pull, search, tag, move, or tidy prompts or skills — "
        + "for example \"save this to Rune\", \"use my Rune prompt\", \"tag and organize my Rune prompts\", or \"turn this into a Rune skill\"."

    public static func isManaged(_ markdown: String) -> Bool {
        markdown.contains(marker)
    }

    public static func installedVersion(of markdown: String) -> Int {
        guard let start = markdown.range(of: versionPrefix)?.upperBound,
              let end = markdown.range(of: " -->", range: start..<markdown.endIndex)?.lowerBound,
              let version = Int(markdown[start..<end]) else {
            return 1
        }
        return version
    }

    public static func renderSkill() -> String {
        SkillStore.renderSkillMarkdown(name: slug, description: summary, body: body)
    }

    public static func renderVaultReference(vaultURL: URL, cliURL: URL? = nil) -> String {
        var text = """
        # Rune vault

        Rune keeps this file current. Prompts go in this folder (absolute path, may contain spaces):

        ```
        \(vaultURL.path)
        ```
        """
        if let cliURL {
            text += """


            Bundled `rune-cli` binary (keeps usage counts, saved variable presets, and folder destinations in sync when tagging, moving, or renaming):

            ```
            \(cliURL.path)
            ```
            """
        }
        return text + "\n"
    }

    private static let body = """
    \(marker)
    \(versionPrefix)\(version) -->

    # Save & Organize in Rune

    Rune is a Mac app that shows the user's prompts and skills. It watches the vault and skills folders live, so changes appear right away with nothing to restart.

    ## Choose what to do

    - **Save a prompt**: reusable text the user will copy, fill in, and send. This is the default when saving.
    - **Find, pull, tag, or organize prompts**: inspect, search, batch-tag, move between folders, rename folders, pin favorites, or audit unused/duplicate tags in the user's Rune vault.
    - **Write a skill**: instructions an agent should load automatically when a task matches. Use this only when the user says "skill" or describes agent behavior.

    If the request names something in the conversation ("this", "what you just did"), write a reusable version of it: keep the intent and the hard-won details, remove names, paths and facts that only applied once. Never save passwords, API keys or other secrets.

    ## Using the bundled `rune-cli` (preferred for searching, tagging & organizing)

    Read `references/vault.md` next to this file for both the **vault folder** and the bundled **`rune-cli`** path (if present). Always quote the CLI path because it may contain spaces.

    When the bundled `rune-cli` binary is available, prefer it for searching, tagging, moving, and folder renames because it atomically updates Rune's `.rune/` metadata (usage counts, saved variable presets, and folder default AI destinations):

    ```bash
    "<rune-cli>" stats --json
    "<rune-cli>" list --json
    "<rune-cli>" search "review" --json
    "<rune-cli>" read "Engineering/arch-review.md" --json
    "<rune-cli>" tag "Engineering/arch-review.md" --add engineering,review
    "<rune-cli>" move "Inbox/draft.md" --to "Engineering"
    "<rune-cli>" folder rename "Old Name" "New Name"
    "<rune-cli>" pin "Engineering/arch-review.md"
    "<rune-cli>" target "Engineering/arch-review.md" --set desktop:cursor
    "<rune-cli>" profile list --json
    "<rune-cli>" profile apply "Swift" --dry-run --json
    "<rune-cli>" profile apply "Swift" --json
    "<rune-cli>" skills mode my-skill slash --json
    "<rune-cli>" skills audit --json
    "<rune-cli>" mcp list --json
    ```

    Use `profile list` / `profile apply` (with `--dry-run` to preview changes first), `skills mode` (`on`, `name`, `slash`, `off`), `skills audit`, and `mcp list` when the user asks to switch Rune profiles, adjust skill context load, check skill health, or inspect MCP servers.

    If the CLI is not listed in `references/vault.md`, you can read and edit Markdown files directly in the vault folder (tagging in-place is always safe; avoid `mv` across folders unless the user confirms, because raw `mv` does not migrate `.rune/` usage history).

    ## Organizing & tagging safely

    When the user asks you to tag, clean up, deduplicate, or reorganize prompts:
    1. Run `stats --json` and `list --json` (or scan the vault) first to see existing folders, tags, and near-duplicate tag groups.
    2. Propose a concise summary of planned changes (e.g., tags to merge, prompts to move, folders to consolidate) and confirm before running large reorganizations (>5 files) unless the user explicitly told you to go ahead.
    3. Reuse existing short lowercase tags and existing folders whenever possible. Preserve every existing frontmatter field (`favorite`, `target`, `source`) unless asked to change it.
    4. Never delete prompts or folders unless the user explicitly asks.

    ## Write a prompt

    1. Read `references/vault.md` next to this file for the vault folder. If that folder does not exist or cannot be written, stop and tell the user. Do not pick another location. If macOS answers "Operation not permitted", follow "If macOS blocks the vault" below.
    2. List the existing subfolders and reuse one that fits. Otherwise write to the vault root.
    3. Create `<Title>.md` (no slashes, colons, or leading `.` in the name) with exactly this shape:

    ```markdown
    ---
    title: "Architecture Decision Review"
    tags: [engineering, review]
    source: "Created with Claude"
    ---

    Review the decision below.

    {{decision}}
    ```

    - Put `title` and `source` in double quotes. Use one to three short lowercase tags and reuse existing ones.
    - Optional frontmatter fields supported by Rune: `favorite: true` (pins the prompt) and `target:` (default AI destination such as `claude`, `chatgpt`, `perplexity`, `desktop:cursor`, `desktop:codex`, `web:gemini`).
    - For `source`, credit where the prompt came from. Separate credits with ` · ` and write links as `Name (https://...)`. When it came from this conversation, use `Created with <your app's name>`.
    - Supported Rune variable syntax (only add variables that change between uses):
      - `{{name}}` and `{{name:default}}` — single-line fill-in
      - `{{notes...}}` and `{{notes...:hint}}` — multi-line text box for pasted context
      - `{{tone:Professional|Casual|Direct}}` — choice picker (first option is default)
      - `{{clipboard}}`, `{{selection}}`, `{{today}}`, `{{today:iso}}`, `{{now}}` — auto-filled dynamic tokens
    - Everything after the second `---` is the prompt itself. Do not repeat the title as a heading.

    ## Write a skill

    1. Choose a short kebab-case name and create `~/.agents/skills/<name>/SKILL.md`:

    ```markdown
    ---
    name: release-notes
    description: "Write release notes from merged changes. Use when the user asks for release notes or a changelog summary."
    ---

    Instructions for the agent.
    ```

    2. Say both what the skill does and when to use it in `description`. Agents decide from that line alone.
    3. Link it into the app you are running in so it loads. Skip a link that already exists:
       - Claude: `ln -s ../../.agents/skills/<name> ~/.claude/skills/<name>`
       - Codex: `ln -s ../../.agents/skills/<name> ~/.codex/skills/<name>`
       - Cursor: `ln -s ../../.agents/skills/<name> ~/.cursor/skills/<name>`
       - Gemini: `ln -s ../../../.agents/skills/<name> ~/.gemini/config/skills/<name>`

       Create the parent folder first if it is missing.

    ## If macOS blocks the vault

    macOS keeps Documents, Desktop, Downloads and iCloud Drive private from each app until the user allows that app. When the vault is in one of them and your app has not been allowed, listing or reading it fails with "Operation not permitted", even though the folder is there.

    Do not look for another way in and do not save somewhere else. Only the user can allow it, and Rune has a screen that walks them through it:

    1. Run `open "rune://vault-access?app=<your app's name>"` with spaces written as `%20`, for example `open "rune://vault-access?app=Claude%20Code"`.
    2. Tell the user in one line that Rune is showing how to allow access, and stop.
    3. When they say it is done, read `references/vault.md` again, because the vault may have moved, then carry on.

    If the command fails, ask the user to turn on access for your app in System Settings > Privacy & Security > Files & Folders.

    ## Before you finish

    - If a file or folder with that name already exists, read it and ask whether to update it or use a new name. Never overwrite silently.
    - Read the file back (or check CLI JSON output) to verify the write succeeded.
    - Tell the user what changed in one clear line. It is already visible in Rune.
    """
}

public enum RuneCompanionError: LocalizedError, Equatable, Sendable {
    case nameTaken(String)

    public var errorDescription: String? {
        switch self {
        case .nameTaken(let path):
            return "You already have your own skill at \(path). Rename it, then install Rune's skill again."
        }
    }
}

extension AgentRuntime {
    /// True when the app has been set up on this Mac, judged by its config folder.
    public func isSetUp(in homeDirectory: URL) -> Bool {
        let root = relativeSkillsPath.split(separator: "/").first.map(String.init) ?? relativeSkillsPath
        var isDirectory: ObjCBool = false
        let path = homeDirectory.appendingPathComponent(root, isDirectory: true).path
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

extension SkillStore {
    private var companionDirectory: URL {
        canonicalSkillsDirectory.appendingPathComponent(RuneCompanionSkill.slug, isDirectory: true)
    }

    private var companionSkillURL: URL {
        companionDirectory.appendingPathComponent("SKILL.md", isDirectory: false)
    }

    public var isCompanionSkillInstalled: Bool {
        guard let raw = try? String(contentsOf: companionSkillURL, encoding: .utf8) else { return false }
        return RuneCompanionSkill.isManaged(raw)
    }

    /// Writes (or refreshes) the skill and links it into each runtime. Links already present are kept.
    public func installCompanionSkill(vaultURL: URL, cliURL: URL? = nil, runtimes: [AgentRuntime]) throws {
        let fm = FileManager.default
        let entryExists = fm.fileExists(atPath: companionDirectory.path) || (try? fm.attributesOfItem(atPath: companionDirectory.path)) != nil
        if entryExists, !isCompanionSkillInstalled {
            throw RuneCompanionError.nameTaken("~/.agents/skills/\(RuneCompanionSkill.slug)")
        }
        // Checked for every runtime before anything is written, so a conflict never leaves a partial install
        for runtime in runtimes {
            let entry = runtimeSkillsDirectory(for: runtime).appendingPathComponent(RuneCompanionSkill.slug)
            if inspectLinkState(at: entry, fm: fm) == .localFolder {
                throw RuneCompanionError.nameTaken("~/\(runtime.relativeSkillsPath)/\(RuneCompanionSkill.slug)")
            }
        }

        try fm.createDirectory(at: companionDirectory, withIntermediateDirectories: true)
        // Preserve user edits to SKILL.md when already installed at the current managed version
        let existingRaw = try? String(contentsOf: companionSkillURL, encoding: .utf8)
        let shouldWriteSkillMD: Bool = {
            guard let existingRaw, RuneCompanionSkill.isManaged(existingRaw) else { return true }
            return RuneCompanionSkill.installedVersion(of: existingRaw) < RuneCompanionSkill.version
        }()
        if shouldWriteSkillMD {
            try Data(RuneCompanionSkill.renderSkill().utf8).write(to: companionSkillURL, options: .atomic)
        }
        try writeCompanionVaultReference(vaultURL: vaultURL, cliURL: cliURL)

        guard let skill = try loadSkills().first(where: { $0.folderName == RuneCompanionSkill.slug }) else { return }
        for runtime in runtimes {
            try setAgentEnabled(runtime, enabled: true, for: skill)
        }
    }

    /// Rewrites an installed skill whose instructions are older than this build's, and reports whether it did.
    /// A user's own skill with the same name is left alone.
    @discardableResult
    public func refreshCompanionSkillIfOutdated(vaultURL: URL? = nil, cliURL: URL? = nil) throws -> Bool {
        guard let raw = try? String(contentsOf: companionSkillURL, encoding: .utf8),
              RuneCompanionSkill.isManaged(raw),
              RuneCompanionSkill.installedVersion(of: raw) < RuneCompanionSkill.version else {
            return false
        }
        try Data(RuneCompanionSkill.renderSkill().utf8).write(to: companionSkillURL, options: .atomic)
        if let vaultURL {
            try writeCompanionVaultReference(vaultURL: vaultURL, cliURL: cliURL)
        }
        return true
    }

    /// Points an installed skill at the vault now in use. Does nothing when the skill is not installed.
    public func updateCompanionVault(_ vaultURL: URL, cliURL: URL? = nil) throws {
        guard isCompanionSkillInstalled else { return }
        try writeCompanionVaultReference(vaultURL: vaultURL, cliURL: cliURL)
    }

    private func writeCompanionVaultReference(vaultURL: URL, cliURL: URL? = nil) throws {
        let url = companionDirectory.appendingPathComponent(RuneCompanionSkill.vaultReferencePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(RuneCompanionSkill.renderVaultReference(vaultURL: vaultURL, cliURL: cliURL).utf8).write(to: url, options: .atomic)
    }
}
