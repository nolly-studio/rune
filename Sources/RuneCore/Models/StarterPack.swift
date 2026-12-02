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

    public static let currentVersion = 1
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

    public init(
        version: Int = RunePackBundle.currentVersion,
        kind: BundleKind,
        name: String,
        description: String = "",
        author: String? = nil,
        createdAt: Date = Date(),
        prompts: [PromptEntry] = [],
        skills: [SkillEntry] = []
    ) {
        self.version = version
        self.kind = kind
        self.name = name
        self.description = description
        self.author = author
        self.createdAt = createdAt
        self.prompts = prompts
        self.skills = skills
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
        }
    }
}
