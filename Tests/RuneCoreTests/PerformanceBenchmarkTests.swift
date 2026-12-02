import Foundation
import Testing
@testable import RuneCore

@Suite("Performance Benchmarks")
struct PerformanceBenchmarkTests {
    private func makeSyntheticPrompts(count: Int) -> ([PromptItem], [String: PromptUsageRecord]) {
        let folders = ["", "Engineering", "Engineering/Swift", "Writing", "Writing/Newsletter", "Research", "Product/Specs", "Design"]
        let tagPool = ["swift", "macos", "review", "writing", "architecture", "prompting", "debug", "refactor", "summary", "email"]
        let sourcePool = [
            "Jane Street · https://x.com/janestreet",
            "https://github.com/apple/swift-evolution/blob/main/README.md",
            "Paul Graham · https://paulgraham.com/greatwork.html",
            ""
        ]
        let now = Date()
        var prompts: [PromptItem] = []
        prompts.reserveCapacity(count)
        var usage: [String: PromptUsageRecord] = [:]
        usage.reserveCapacity(count)

        let longBody = """
        # Role
        You are a senior systems engineer reviewing {{component_name}} for {{platform:macOS 15+|iOS 18+}}.

        ## Context
        Analyze the following architecture notes and produce a concise, actionable review with concrete trade-offs,
        performance profiling hypotheses, memory ownership guarantees, and Swift concurrency safety checks.

        ### Input Material
        {{notes...}}

        ## Checklist
        - Check latency budgets under 16ms frame deadlines
        - Inspect allocations inside hot loops and SwiftUI body evaluations
        - Validate edge cases around {{audience:engineers}} on {{today:iso}}
        - Keep recommendations specific and measurable without breaking existing contracts.
        """

        for idx in 0..<count {
            let folder = folders[idx % folders.count]
            let fileName = "prompt-\(idx).md"
            let relPath = folder.isEmpty ? fileName : "\(folder)/\(fileName)"
            let tags = [tagPool[idx % tagPool.count], tagPool[(idx + 3) % tagPool.count]]
            let source = sourcePool[idx % sourcePool.count]
            var extra: [String: String] = [:]
            if !source.isEmpty {
                extra["source"] = source
            }
            let updatedAt = now.addingTimeInterval(-Double((idx % 90) * 3600 + (idx % 59) * 60))
            let prompt = PromptItem(
                id: relPath,
                title: "Architecture Review Template \(idx)",
                folder: folder,
                tags: tags,
                isFavorite: idx % 25 == 0,
                body: longBody + "\n\nVariant #\(idx) focused on swift architecture review.",
                fileURL: URL(fileURLWithPath: "/tmp/synthetic-vault/\(relPath)"),
                updatedAt: updatedAt,
                extraFrontmatter: extra
            )
            prompts.append(prompt)
            if idx % 2 == 0 {
                usage[relPath] = PromptUsageRecord(
                    useCount: (idx % 20) + 1,
                    lastUsedAt: now.addingTimeInterval(-Double((idx % 30) * 1800))
                )
            }
        }
        return (prompts, usage)
    }

    @Test("2,000-prompt row metadata, search, sort, and vault load benchmark")
    func benchmarkLargeVaultHotPaths() throws {
        let count = 2_000
        let (prompts, usage) = makeSyntheticPrompts(count: count)
        let clock = ContinuousClock()

        // 1. Row metadata extraction (simulates scrolling through 2,000 rows: first pass + cached pass)
        var totalVars = 0
        var totalBylines = 0
        let rowMetaColdDuration = clock.measure {
            for prompt in prompts {
                totalVars += prompt.variables.count
                if prompt.sourceByline != nil {
                    totalBylines += 1
                }
                _ = prompt.sourceAvatarURLs
            }
        }
        let rowMetaWarmDuration = clock.measure {
            for prompt in prompts {
                totalVars += prompt.variables.count
                if prompt.sourceByline != nil {
                    totalBylines += 1
                }
                _ = prompt.sourceAvatarURLs
            }
        }
        #expect(totalVars == count * 5 * 2)
        #expect(totalBylines > 0)

        // 2. Empty-query sort (recentlyUsed) across 2,000 prompts
        var sortedCount = 0
        let sortDuration = clock.measure {
            let res = SearchEngine.filterPrompts(prompts, query: "", sort: .recentlyUsed, usage: usage)
            sortedCount = res.count
        }
        #expect(sortedCount == count)

        // 3. Multi-token search across 2,000 prompts (cold index + warm repeat keystroke)
        var searchCount = 0
        let searchColdDuration = clock.measure {
            let res = SearchEngine.filterPrompts(prompts, query: "swift architecture review", sort: .recentlyUsed, usage: usage)
            searchCount = res.count
        }
        let searchWarmDuration = clock.measure {
            let res = SearchEngine.filterPrompts(prompts, query: "swift architecture", sort: .recentlyUsed, usage: usage)
            searchCount = res.count
        }
        let top5Duration = clock.measure {
            let res = SearchEngine.topPrompts(prompts, query: "swift architecture", sort: .recentlyUsed, usage: usage, limit: 5)
            #expect(res.count == 5)
        }
        #expect(searchCount == count)

        // 4. Usage JSON encode + decode (2,000 records)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let usageStore = UsageTrackerStore(fileURL: tempDir.appendingPathComponent("usage.json"))
        try usageStore.save(usage)
        var decodedUsageCount = 0
        let usageDecodeDuration = clock.measure {
            decodedUsageCount = usageStore.load().count
        }
        #expect(decodedUsageCount == usage.count)

        // 5. Disk vault load (500 markdown files): cold load + warm reload
        let vaultDir = tempDir.appendingPathComponent("vault", isDirectory: true)
        let vaultStore = PromptVaultStore(vaultURL: vaultDir)
        try vaultStore.ensureVaultReady(seedIfEmpty: false)
        for prompt in prompts.prefix(500) {
            let dir = prompt.folder.isEmpty ? vaultDir : vaultDir.appendingPathComponent(prompt.folder, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = vaultDir.appendingPathComponent(prompt.id)
            let serialized = FrontmatterParser.serialize(
                title: prompt.title,
                tags: prompt.tags,
                isFavorite: prompt.isFavorite,
                extraFields: prompt.extraFrontmatter,
                body: prompt.body
            )
            try Data(serialized.utf8).write(to: fileURL)
        }

        var loadedCold = 0
        let coldLoadDuration = clock.measure {
            loadedCold = (try? vaultStore.loadPrompts().count) ?? 0
        }
        #expect(loadedCold == 500)

        var loadedWarm = 0
        let warmLoadDuration = clock.measure {
            loadedWarm = (try? vaultStore.loadPrompts().count) ?? 0
        }
        #expect(loadedWarm == 500)

        func ms(_ d: Duration) -> String {
            let millis = Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
            return String(format: "%.2f ms", millis)
        }

        print("""
        [RUNE BENCHMARK]
          rowMeta cold (2000):      \(ms(rowMetaColdDuration))
          rowMeta cached (2000):    \(ms(rowMetaWarmDuration))
          sort empty (2000):        \(ms(sortDuration))
          search cold (2000):       \(ms(searchColdDuration))
          search warm (2000):       \(ms(searchWarmDuration))
          top-5 QuickPicker (2000): \(ms(top5Duration))
          usage.json decode (1000): \(ms(usageDecodeDuration))
          vault load cold (500):    \(ms(coldLoadDuration))
          vault load warm (500):    \(ms(warmLoadDuration))
        """)
    }
}
