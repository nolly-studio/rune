import Foundation

public enum StarterPackRole: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case writingAndEmail = "writing"
    case everydayWork = "everyday"
    case marketing = "marketing"
    case productAndStrategy = "product"
    case researchAndLearning = "research"
    case engineering = "engineering"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .writingAndEmail: return "Writing & Email"
        case .everydayWork: return "Everyday Work"
        case .marketing: return "Marketing & Copy"
        case .productAndStrategy: return "Product & Strategy"
        case .researchAndLearning: return "Research & Learning"
        case .engineering: return "Engineering"
        }
    }
}

public struct StarterPackPrompt: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(folder)/\(title)" }
    public let title: String
    public let folder: String
    public let tags: [String]
    public let isFavorite: Bool
    /// One line for browsing: what you get, not how it works.
    public let summary: String
    public let body: String

    public init(
        title: String,
        folder: String,
        tags: [String] = [],
        isFavorite: Bool = false,
        summary: String = "",
        body: String
    ) {
        self.title = title
        self.folder = folder
        self.tags = tags
        self.isFavorite = isFavorite
        self.summary = summary
        self.body = body
    }
}

public struct StarterPack: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let role: StarterPackRole
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let recommendedForGeneral: Bool
    public let prompts: [StarterPackPrompt]

    public init(
        id: String,
        role: StarterPackRole,
        title: String,
        subtitle: String,
        systemImage: String,
        recommendedForGeneral: Bool,
        prompts: [StarterPackPrompt]
    ) {
        self.id = id
        self.role = role
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.recommendedForGeneral = recommendedForGeneral
        self.prompts = prompts
    }
}

public struct RunePackBundle: Codable, Equatable, Sendable {
    public enum BundleKind: String, Codable, Equatable, Sendable {
        case prompts
        case skill
        case mixed
        case setup
    }

    public struct PromptEntry: Codable, Equatable, Sendable {
        public let title: String
        public let folder: String
        public let tags: [String]
        public let isFavorite: Bool
        public let source: String?
        public let target: String?
        public let body: String

        public init(
            title: String,
            folder: String = "",
            tags: [String] = [],
            isFavorite: Bool = false,
            source: String? = nil,
            target: String? = nil,
            body: String
        ) {
            self.title = title
            self.folder = folder
            self.tags = tags
            self.isFavorite = isFavorite
            self.source = source
            self.target = target
            self.body = body
        }
    }

    public struct SkillEntry: Identifiable, Codable, Equatable, Sendable {
        public var id: String { slug }
        public let slug: String
        public let name: String
        public let description: String
        public let filesBase64: [String: String] // relativePath -> base64 data (includes SKILL.md)

        public init(
            slug: String,
            name: String,
            description: String,
            filesBase64: [String: String]
        ) {
            self.slug = slug
            self.name = name
            self.description = description
            self.filesBase64 = filesBase64
        }
    }

    public struct ProfileEntry: Codable, Equatable, Sendable {
        public let name: String
        public let modes: [String: SkillMode]
        public let defaultUnlistedMode: SkillMode
        public let mcpStates: [String: [String: Bool]]?

        public init(
            name: String,
            modes: [String: SkillMode],
            defaultUnlistedMode: SkillMode = .off,
            mcpStates: [String: [String: Bool]]? = nil
        ) {
            self.name = name
            self.modes = modes
            self.defaultUnlistedMode = defaultUnlistedMode
            self.mcpStates = mcpStates
        }
    }

    public struct MCPServerEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
        public var id: String { name }
        public let name: String
        public let transport: MCPTransportKind
        public let command: String?
        public let args: [String]
        public let url: String?
        /// Keys and `${KEY}` placeholders ONLY — never raw secrets.
        public let envPlaceholders: [String: String]
        public let harnesses: [String]
        public let notes: String?

        private enum CodingKeys: String, CodingKey {
            case name
            case transport
            case command
            case args
            case url
            case envPlaceholders
            case harnesses
            case notes
        }

        public init(
            name: String,
            transport: MCPTransportKind = .stdio,
            command: String? = nil,
            args: [String] = [],
            url: String? = nil,
            envPlaceholders: [String: String] = [:],
            harnesses: [String] = [],
            notes: String? = nil
        ) {
            self.name = name
            self.transport = transport
            self.command = command
            self.args = args
            self.url = url
            self.envPlaceholders = envPlaceholders
            self.harnesses = harnesses
            self.notes = notes
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try container.decode(String.self, forKey: .name)
            self.transport = try container.decodeIfPresent(MCPTransportKind.self, forKey: .transport) ?? .stdio
            self.command = try container.decodeIfPresent(String.self, forKey: .command)
            self.args = try container.decodeIfPresent([String].self, forKey: .args) ?? []
            self.url = try container.decodeIfPresent(String.self, forKey: .url)
            self.envPlaceholders = try container.decodeIfPresent([String: String].self, forKey: .envPlaceholders) ?? [:]
            self.harnesses = try container.decodeIfPresent([String].self, forKey: .harnesses) ?? []
            self.notes = try container.decodeIfPresent(String.self, forKey: .notes)
        }
    }

    public static let currentVersion = 2
    public static let fileExtension = "runepack"
    public static let utTypeIdentifier = "com.jordangilliam.rune.pack"

    public let version: Int
    public let kind: BundleKind
    public let name: String
    public let description: String
    public let author: String?
    public let createdAt: Date
    public let prompts: [PromptEntry]
    public let skills: [SkillEntry]
    public let profile: ProfileEntry?
    public let mcpServers: [MCPServerEntry]

    private enum CodingKeys: String, CodingKey {
        case version
        case kind
        case name
        case description
        case author
        case createdAt
        case prompts
        case skills
        case profile
        case mcpServers
    }

    public init(
        version: Int = RunePackBundle.currentVersion,
        kind: BundleKind,
        name: String,
        description: String = "",
        author: String? = nil,
        createdAt: Date = Date(),
        prompts: [PromptEntry] = [],
        skills: [SkillEntry] = [],
        profile: ProfileEntry? = nil,
        mcpServers: [MCPServerEntry] = []
    ) {
        self.version = version
        self.kind = kind
        self.name = name
        self.description = description
        self.author = author
        self.createdAt = createdAt
        self.prompts = prompts
        self.skills = skills
        self.profile = profile
        self.mcpServers = mcpServers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decode(Int.self, forKey: .version)
        self.kind = try container.decode(BundleKind.self, forKey: .kind)
        self.name = try container.decode(String.self, forKey: .name)
        self.description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.author = try container.decodeIfPresent(String.self, forKey: .author)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.prompts = try container.decodeIfPresent([PromptEntry].self, forKey: .prompts) ?? []
        self.skills = try container.decodeIfPresent([SkillEntry].self, forKey: .skills) ?? []
        self.profile = try container.decodeIfPresent(ProfileEntry.self, forKey: .profile)
        self.mcpServers = try container.decodeIfPresent([MCPServerEntry].self, forKey: .mcpServers) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(kind, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encode(description, forKey: .description)
        try container.encodeIfPresent(author, forKey: .author)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(prompts, forKey: .prompts)
        try container.encode(skills, forKey: .skills)
        try container.encodeIfPresent(profile, forKey: .profile)
        if !mcpServers.isEmpty {
            try container.encode(mcpServers, forKey: .mcpServers)
        }
    }

    /// Configured JSONEncoder using pretty-printed sorted keys and ISO-8601 timestamps.
    public static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// Configured JSONDecoder accepting both standard and fractional-second ISO-8601 timestamps.
    public static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)

            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) {
                return date
            }

            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: value) {
                return date
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date string: \(value)"
            )
        }
        return decoder
    }
}

public enum ExportTarget: Identifiable, Equatable, Sendable {
    case prompt(PromptItem)
    case prompts([PromptItem], label: String)
    case folder(String)
    case skill(Skill)
    case setupBundle(profile: SkillProfile, skills: [Skill], prompts: [PromptItem], mcpServers: [MCPServerRecord])

    public var id: String {
        switch self {
        case .prompt(let prompt):
            return "prompt:\(prompt.id)"
        case .prompts(let prompts, let label):
            let ids = prompts.map(\.id).joined(separator: ",")
            return "prompts:\(label):\(ids)"
        case .folder(let folder):
            return "folder:\(folder)"
        case .skill(let skill):
            return "skill:\(skill.id)"
        case .setupBundle(let profile, let skills, let prompts, let mcpServers):
            return "setup:\(profile.id):\(skills.count):\(prompts.count):\(mcpServers.count)"
        }
    }

    public var displayTitle: String {
        switch self {
        case .prompt(let prompt):
            return prompt.title
        case .prompts(_, let label):
            return label
        case .folder(let folder):
            return folder
        case .skill(let skill):
            return skill.name
        case .setupBundle(let profile, _, _, _):
            return profile.name
        }
    }

    public var suggestedFileStem: String {
        switch self {
        case .prompt(let prompt):
            return PromptPackCodec.sanitizedFilenameStem(from: prompt.title, fallback: "prompt")
        case .prompts(_, let label):
            return PromptPackCodec.sanitizedFilenameStem(from: label, fallback: "prompts-pack")
        case .folder(let folder):
            let tail = folder.split(separator: "/").last.map(String.init) ?? folder
            return PromptPackCodec.sanitizedFilenameStem(from: tail, fallback: "folder-pack")
        case .skill(let skill):
            return PromptPackCodec.sanitizedFilenameStem(from: skill.folderName.isEmpty ? skill.name : skill.folderName, fallback: "skill")
        case .setupBundle(let profile, _, _, _):
            return PromptPackCodec.sanitizedFilenameStem(from: profile.name, fallback: "setup-bundle")
        }
    }
}
