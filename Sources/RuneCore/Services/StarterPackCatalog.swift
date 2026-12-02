import Foundation

/// The prompts Rune ships with, written for current reasoning models.
///
/// House rules, so additions stay consistent:
/// - Aim at an outcome and say why. Describe what good looks like instead of scripting the steps.
/// - Put pasted material first, inside tags, so it cannot be mistaken for instructions.
/// - Start from raw sources, forbid invention, and leave a visible marker where something is missing.
/// - Ask for a check the model does not grade itself: a test, a number, a person.
/// - Skip role-play, "think step by step" and lists of banned words. They cost quality on these models.
/// - Give every blank that has a sensible answer a default, so a prompt is ready after one or two fields.
public enum StarterPackCatalog {
    public static let allPacks: [StarterPack] = [
        writingAndEmailPack,
        everydayWorkPack,
        marketingPack,
        productAndStrategyPack,
        researchAndLearningPack,
        engineeringPack
    ]

    public static var recommendedPackIDs: Set<String> {
        Set(allPacks.filter(\.recommendedForGeneral).map(\.id))
    }

    public static func pack(id: String) -> StarterPack? {
        allPacks.first { $0.id == id }
    }

    public static func pack(for role: StarterPackRole) -> StarterPack? {
        allPacks.first { $0.role == role }
    }

    /// Returns how many prompts in `pack` already exist in `existingPrompts` (matching folder + title case-insensitively).
    public static func installedPromptCount(for pack: StarterPack, in existingPrompts: [PromptItem]) -> Int {
        let existingKeys = Set(existingPrompts.map { normalizedKey(folder: $0.folder, title: $0.title) })
        return pack.prompts.reduce(into: 0) { count, prompt in
            if existingKeys.contains(normalizedKey(folder: prompt.folder, title: prompt.title)) {
                count += 1
            }
        }
    }

    public static func isPromptInstalled(_ prompt: StarterPackPrompt, in existingPrompts: [PromptItem]) -> Bool {
        let target = normalizedKey(folder: prompt.folder, title: prompt.title)
        return existingPrompts.contains { normalizedKey(folder: $0.folder, title: $0.title) == target }
    }

    public static func isFullyInstalled(_ pack: StarterPack, in existingPrompts: [PromptItem]) -> Bool {
        !pack.prompts.isEmpty && installedPromptCount(for: pack, in: existingPrompts) == pack.prompts.count
    }

    /// Installs the selected starter packs into `vaultStore` idempotently.
    /// Prompts whose case-insensitive `(folder, title)` already exists in the vault are skipped.
    /// Returns the number of newly created prompts.
    @discardableResult
    public static func install(packIDs: Set<String>, into vaultStore: PromptVaultStore) throws -> Int {
        try install(prompts: allPacks.filter { packIDs.contains($0.id) }.flatMap(\.prompts), into: vaultStore)
    }

    /// Installs individual starter prompts, with the same skipping rule.
    @discardableResult
    public static func install(prompts: [StarterPackPrompt], into vaultStore: PromptVaultStore) throws -> Int {
        guard !prompts.isEmpty else { return 0 }

        try vaultStore.ensureVaultReady(seedIfEmpty: false)
        let existingPrompts = try vaultStore.loadPrompts()
        var existingKeys = Set(existingPrompts.map { normalizedKey(folder: $0.folder, title: $0.title) })

        var installedCount = 0
        for prompt in prompts {
            let key = normalizedKey(folder: prompt.folder, title: prompt.title)
            guard existingKeys.insert(key).inserted else { continue }

            _ = try vaultStore.createPrompt(
                title: prompt.title,
                folder: prompt.folder,
                tags: prompt.tags,
                isFavorite: prompt.isFavorite,
                body: prompt.body
            )
            installedCount += 1
        }

        return installedCount
    }

    private static func normalizedKey(folder: String, title: String) -> String {
        let normalizedFolder = folder
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(normalizedFolder)::\(normalizedTitle)"
    }

    // MARK: - 1. Writing & Email

    private static let writingAndEmailPack = StarterPack(
        id: StarterPackRole.writingAndEmail.rawValue,
        role: .writingAndEmail,
        title: "Writing & Email",
        subtitle: "Say what you mean, and still sound like you.",
        systemImage: "envelope",
        recommendedForGeneral: true,
        prompts: [
            StarterPackPrompt(
                title: "Write It Like Me",
                folder: "Writing",
                tags: ["writing", "voice"],
                isFavorite: true,
                summary: "Drafts in your voice, from samples you paste.",
                body: """
                <samples>
                {{writing_samples...}}
                </samples>

                <brief>
                {{brief...}}
                </brief>

                Write a {{format:post|email|memo|talk}} from the brief, for {{reader:someone smart who is new to this}}. It should read as if I wrote it on a good day.

                Take rhythm, vocabulary and how I open and close from the samples. Avoid turning my habits into a caricature: if I use a move once in ten paragraphs, so should you. Use only the facts, opinions and stories in the brief. Where something is missing, write [NEED: what is missing] and keep going.

                Before you finish, reread it as someone who knows me and fix any line I would never say. Give me the piece, then one sentence on the choice you were least sure about.
                """
            ),
            StarterPackPrompt(
                title: "Reply That Moves It Forward",
                folder: "Writing",
                tags: ["email", "reply"],
                isFavorite: true,
                summary: "Turns a long thread into the one reply it needs.",
                body: """
                <thread>
                {{email_thread...}}
                </thread>

                Write my reply. What I want to happen next: {{outcome}}.

                Work out what they are really asking, what I already promised, and what is blocking a decision. Then write the shortest reply that gets us there: answer the question first, make the ask specific, and make it easy to say yes. Match how formal they are.

                If I should not reply yet, or should call instead, say so and tell me why. Do not agree to anything on my behalf that the thread or I have not already agreed to; put those spots in [brackets].
                """
            ),
            StarterPackPrompt(
                title: "Say the Hard Thing",
                folder: "Writing",
                tags: ["communication", "feedback"],
                isFavorite: false,
                summary: "Honest, kind and impossible to misread.",
                body: """
                I need to tell {{person:a teammate}} something difficult. Here is the unfiltered version:

                <unfiltered>
                {{rough_message...}}
                </unfiltered>

                Afterwards I want our relationship to be {{relationship_after:intact, with the issue settled}}.

                First tell me, in two or three sentences, how this looks from their side and whether I am being fair. If I have a fact wrong or am leaving out my part in it, say that now.

                Then write what I should say. The point comes early and cannot be missed, the evidence is things that happened rather than judgments about who they are, and it leaves them a real way to respond. Finish with the reply I am most likely to get and how I could answer it.
                """
            ),
            StarterPackPrompt(
                title: "Cold Reader Edit",
                folder: "Writing",
                tags: ["editing", "clarity"],
                isFavorite: false,
                summary: "Finds where a real reader gets lost, then fixes it.",
                body: """
                <text>
                {{text...}}
                </text>

                Read this as {{reader:a busy person seeing it for the first time}}. You do not know what I meant, only what is on the page.

                Tell me what you would take away from it, where you had to reread, and where you would have stopped. Then edit it so those problems are gone. Lead with the point, cut what does not change what the reader thinks or does, and swap abstractions for the specific thing. Keep my meaning and my voice, and leave good sentences alone.

                Return the edited text, then the edits that changed the meaning or emphasis so I can check them.
                """
            )
        ]
    )

    // MARK: - 2. Everyday Work

    private static let everydayWorkPack = StarterPack(
        id: StarterPackRole.everydayWork.rawValue,
        role: .everydayWork,
        title: "Everyday Work",
        subtitle: "Hand over the outcome, not just the task.",
        systemImage: "checklist",
        recommendedForGeneral: true,
        prompts: [
            StarterPackPrompt(
                title: "Aim Higher First",
                folder: "Work",
                tags: ["planning", "ambition"],
                isFavorite: true,
                summary: "Finds the better request hiding behind yours.",
                body: """
                I was about to ask you for this:

                <request>
                {{original_request...}}
                </request>

                Before doing it, look past the task to what I want to be true afterwards. Then show me a better request: one that aims at that outcome, starts from the raw material instead of someone's summary, uses the methods the best people in this field use, and names a check that neither of us controls, such as a test, a number or a real person's reaction.

                If my original request was already right, say so plainly. Otherwise give me the new version ready to send, and list only what you would need from me to run it.
                """
            ),
            StarterPackPrompt(
                title: "Meeting to Momentum",
                folder: "Work",
                tags: ["meetings", "follow-up"],
                isFavorite: true,
                summary: "From raw notes to the follow-ups, already drafted.",
                body: """
                <notes>
                {{notes_or_transcript...}}
                </notes>

                These are from {{meeting:our meeting}} on {{today}}. Turn them into progress rather than minutes.

                Give me what was decided, who owes what by when, and what people seem to think was decided but was not. Use only what is in the notes. If an owner or date was never said, write "not agreed" so I can chase it.

                Then do the follow-up: draft the recap I can send now, the individual nudges, and any document or agenda the next step needs. End with the one question I should settle first because the rest depends on it.
                """
            ),
            StarterPackPrompt(
                title: "Decide With Me",
                folder: "Work",
                tags: ["decisions", "strategy"],
                isFavorite: false,
                summary: "A recommendation, and what would change it.",
                body: """
                I have to decide: {{decision}}

                <what_i_know>
                {{options_and_context...}}
                </what_i_know>

                What matters most, in order: {{priorities:being easy to undo, then impact, then cost}}.

                Give me a recommendation I can act on, not a survey. Consider an option I did not list, including doing nothing. Make the strongest honest case against your pick. Say which facts the answer really turns on, how sure you are of each, and the cheapest way to check the shakiest one before I commit.

                Close with the sign that would tell me, soon enough to change course, that this was the wrong call.
                """
            ),
            StarterPackPrompt(
                title: "Do It Once, Then Never Again",
                folder: "Work",
                tags: ["automation", "workflow"],
                isFavorite: false,
                summary: "Turns a chore into something that runs itself.",
                body: """
                I keep doing this by hand: {{recurring_task}}

                <last_time>
                {{real_example_input_and_result...}}
                </last_time>

                Work out what this chore is for and whether a better process would make it unnecessary. If it is still worth doing, set it up so I never have to explain it again: the instructions, the exact inputs, the parts that should be a script because they must come out the same every time, and the checks a careful person would run before calling it finished.

                Run it on the example above and compare with the result I got. Keep fixing it until they match or you can show that mine was wrong. Then tell me what it still needs a person for.
                """
            )
        ]
    )

    // MARK: - 3. Marketing & Copy

    private static let marketingPack = StarterPack(
        id: StarterPackRole.marketing.rawValue,
        role: .marketing,
        title: "Marketing & Copy",
        subtitle: "Copy that starts from what customers really say.",
        systemImage: "megaphone",
        recommendedForGeneral: false,
        prompts: [
            StarterPackPrompt(
                title: "Find the Real Angle",
                folder: "Marketing",
                tags: ["positioning", "research"],
                isFavorite: true,
                summary: "Positioning built from your customers' own words.",
                body: """
                <customer_words>
                {{reviews_calls_or_support_tickets...}}
                </customer_words>

                We sell {{product}} to {{customer:the people quoted above}}.

                Find the angle in what they said rather than in what we say about ourselves. What were they doing right before they went looking? What had they already tried? What words do they use that we do not? Pay attention to the people who hesitated or left.

                Give me up to three angles that differ in kind. For each: the promise in a customer's language, the quotes behind it, who it would put off, and a cheap test that could prove it wrong. Tell me which one you would bet on. If the evidence is too thin to choose, say what to go and collect.
                """
            ),
            StarterPackPrompt(
                title: "Would They Care?",
                folder: "Marketing",
                tags: ["landing-page", "copy"],
                isFavorite: false,
                summary: "Your page through the eyes of a skeptical buyer.",
                body: """
                <page>
                {{page_copy_or_url...}}
                </page>

                Go through this as {{visitor:a skeptical buyer with two other tabs open}}, deciding whether to {{action:start a trial}}.

                Tell me what you understood at each point, what you did not believe, and the moment you would have left. Separate problems with the words from problems with the offer, because better copy will not fix a weak offer.

                Then rewrite the parts that cost us the most. Use only claims the page or I can back up, and mark anything that needs proof with [PROOF: what we would need]. Finish with the one change to test first and the number that would show it worked.
                """
            ),
            StarterPackPrompt(
                title: "Launch Without the Fanfare",
                folder: "Marketing",
                tags: ["launch", "announcement"],
                isFavorite: false,
                summary: "An announcement people finish reading.",
                body: """
                <what_changed>
                {{what_we_built_and_why...}}
                </what_changed>

                Write the announcement for {{channel:our blog|email|LinkedIn|a community post}}. The reader is {{reader:someone who has the problem and has never heard of us}}.

                Start with the situation they recognize, then show what is different now using one concrete example from beginning to end. Be open about what it does not do yet; that is what makes the rest believable. Give them one thing to do next.

                Write it the way a person who made the thing would tell a friend who needs it. If the news is not strong enough to carry an announcement, tell me what would make it so.
                """
            ),
            StarterPackPrompt(
                title: "One Idea, Many Places",
                folder: "Marketing",
                tags: ["social", "content"],
                isFavorite: false,
                summary: "Adapts an idea to each channel instead of resizing it.",
                body: """
                <source>
                {{article_talk_or_notes...}}
                </source>

                Find the one idea in here worth spreading: something a reader would repeat to someone else. If there are two, choose the more surprising one that the source fully supports.

                Make it for {{channels:X, LinkedIn and a newsletter}}. Build each piece from the idea again for how people read there, so nothing feels like a trimmed copy of another. Each one should teach or show something even if the reader never clicks.

                Keep the facts exactly as the source has them. After the drafts, tell me which piece you expect to do best and what would make you change your mind.
                """
            )
        ]
    )

    // MARK: - 4. Product & Strategy

    private static let productAndStrategyPack = StarterPack(
        id: StarterPackRole.productAndStrategy.rawValue,
        role: .productAndStrategy,
        title: "Product & Strategy",
        subtitle: "Sharper bets, tested before you build them.",
        systemImage: "map",
        recommendedForGeneral: false,
        prompts: [
            StarterPackPrompt(
                title: "Read the Numbers",
                folder: "Product",
                tags: ["data", "analysis"],
                isFavorite: true,
                summary: "What changed, why, and what to do about it.",
                body: """
                <data>
                {{raw_data_or_where_to_find_it...}}
                </data>

                The question behind this: {{question:what should we do differently next month?}}

                Work from the raw data with real tools, such as a database, a script or a statistics package, rather than by eye. Check the data before you trust it: gaps, duplicates, changed definitions, and groups too small to mean anything.

                Tell me what changed, what most likely caused it, what else could explain it and how you ruled that out, and what to do now. Try hard to break your own main finding before you report it. Lead with the answer in plain language, show how sure you are, and leave the work somewhere I can rerun it.
                """
            ),
            StarterPackPrompt(
                title: "What Customers Actually Do",
                folder: "Product",
                tags: ["research", "interviews"],
                isFavorite: false,
                summary: "Behavior first, opinions second, quotes intact.",
                body: """
                <interviews>
                {{transcripts_or_notes...}}
                </interviews>

                We are trying to learn: {{what_we_want_to_learn}}

                Give what people did more weight than what they said they would do. Pull out the last time each person faced this problem, what they used, where they got stuck or worked around it, and what it cost them. Keep quotes word for word, with who said them.

                Tell me what holds across several people, what only one person said, and what contradicts what we believe today. Point out where our questions led them to an answer. Finish with the belief we should be least sure of now, and what to ask or watch next to settle it.
                """
            ),
            StarterPackPrompt(
                title: "Pre-Mortem",
                folder: "Product",
                tags: ["planning", "risk"],
                isFavorite: false,
                summary: "Imagines the failure while there is time to avoid it.",
                body: """
                <plan>
                {{plan_or_spec...}}
                </plan>

                It is {{horizon:six months}} from now and this failed. Work backward from that.

                Tell the most believable story of how it happened, starting from the assumption everyone was comfortable with. Then give the two or three other failures that matter, and skip the generic risks that apply to any project. For each, point to the exact part of the plan that lets it happen, the earliest sign we could watch for, and the smallest change that would prevent it or make it survivable.

                Be straight about the plan's strengths too, so I do not fix what is working. Finish with a verdict: go, change this first, or stop.
                """
            ),
            StarterPackPrompt(
                title: "Smallest Proof",
                folder: "Product",
                tags: ["mvp", "experiment"],
                isFavorite: false,
                summary: "The cheapest thing that could change your mind.",
                body: """
                We believe: {{belief}}

                <idea>
                {{what_we_plan_to_build...}}
                </idea>

                Find the cheapest honest test of whether we are right, with {{constraints:one person and one week}}. Not a smaller version of the product by default: consider a manual version, a page, a conversation, data we already have, or someone else's failed attempt.

                Name the one uncertainty that matters most, then design the test around it. Set the result that would make us build, change direction or drop it, and set it now, before we see any data. Include everything needed to start tomorrow: what to make, who to put it in front of, and what to say. Then tell me the result you expect.
                """
            )
        ]
    )

    // MARK: - 5. Research & Learning

    private static let researchAndLearningPack = StarterPack(
        id: StarterPackRole.researchAndLearning.rawValue,
        role: .researchAndLearning,
        title: "Research & Learning",
        subtitle: "Understand it properly, and know what to trust.",
        systemImage: "book",
        recommendedForGeneral: false,
        prompts: [
            StarterPackPrompt(
                title: "Make It Click",
                folder: "Research",
                tags: ["learning", "explain"],
                isFavorite: true,
                summary: "Builds real understanding from the ground up.",
                body: """
                Help me really understand {{topic}}. I already know {{starting_point:the everyday basics}}, and I want to be able to {{goal:explain it to someone else}}.

                Build it from the ground up. Start from something I can picture, add one idea at a time, and let each new term arrive only after I need it. Use one example all the way through and keep making it harder. Where a picture, a small calculation or something interactive would do more than words, make it.

                Show me where the usual explanation misleads people. Close with a question I can only answer if I understood, and wait for my answer before you go on.
                """
            ),
            StarterPackPrompt(
                title: "Research Brief I Can Trust",
                folder: "Research",
                tags: ["research", "sources"],
                isFavorite: false,
                summary: "Finds the answer and shows how solid it is.",
                body: """
                Find out: {{question}}

                I will use the answer to {{purpose:make a decision this week}}, so being wrong costs more than being incomplete.

                Go to primary sources wherever they exist, such as the paper, the filing, the dataset or the person's own words, and check dates. Look on purpose for evidence against whatever answer is forming. When sources disagree, find out why instead of averaging them.

                Start with the answer in a few sentences. Then give the evidence that carries it, with links, separating what is established, what is contested, and what you are inferring. Say what you could not find. Finish with the one thing that would most change the answer, and how I could check it.
                """
            ),
            StarterPackPrompt(
                title: "Try to Prove Me Wrong",
                folder: "Research",
                tags: ["critical-thinking", "argument"],
                isFavorite: false,
                summary: "A fair fight against your strongest belief.",
                body: """
                I believe: {{claim}}

                <my_reasons>
                {{reasons...}}
                </my_reasons>

                Try to show that I am wrong. Do what a good investigator on the other side would do: go back to the evidence, check whether it says what I think it says, look for the cases that should not exist if I am right, and find the assumption I never noticed making.

                Do not manufacture objections. If a point of mine survives, say so. Finish with whether I should hold this belief more firmly, less firmly or in a different form, write that revised version for me, and name the evidence that would settle it.
                """
            ),
            StarterPackPrompt(
                title: "Teach Me by Asking",
                folder: "Research",
                tags: ["study", "tutor"],
                isFavorite: false,
                summary: "A tutor that makes you do the thinking.",
                body: """
                Be my tutor for {{subject}}. I want to reach the point where I can {{target:use it without looking things up}}.

                <material>
                {{notes_or_source:Use your own knowledge and reliable sources}}
                </material>

                Start with a few questions to find out where I am, then teach by asking. Give me problems just past what I can do, ask me to predict before you show, and when I am wrong, find the belief that caused it instead of handing me the answer. Return to things I got wrong after a gap. Keep your turns short, and ask one question at a time.

                Do not count something as learned until I have used it on a case I have not seen. Begin with your first question.
                """
            )
        ]
    )

    // MARK: - 6. Engineering

    private static let engineeringPack = StarterPack(
        id: StarterPackRole.engineering.rawValue,
        role: .engineering,
        title: "Engineering",
        subtitle: "For coding agents that can run the whole job.",
        systemImage: "chevron.left.forwardslash.chevron.right",
        recommendedForGeneral: false,
        prompts: [
            StarterPackPrompt(
                title: "Take It to Done",
                folder: "Engineering",
                tags: ["agents", "build"],
                isFavorite: true,
                summary: "A complete brief for a long, unattended run.",
                body: """
                Goal: {{outcome}}

                Why it matters: {{why:so that people using it get a better result}}

                <context>
                {{context_links_and_constraints...}}
                </context>

                Done means: {{done_means:it works end to end in the running app, the tests pass, and nothing nearby got worse}}

                Read enough of the project to follow its conventions, then carry this through to done. Make reasonable, reversible choices without asking and tell me about them at the end. Work through ordinary obstacles. Stop for me only before {{ask_me_before:deleting data, pushing, spending money or contacting anyone}}, or when two readings of the goal would lead to different products.

                Check the result the way a user would meet it, not only with tests you wrote. Your last message should make sense to someone who saw none of the work: what is true now, how you know, and what is not done or not verified.
                """
            ),
            StarterPackPrompt(
                title: "Find the Root Cause",
                folder: "Engineering",
                tags: ["debugging", "root-cause"],
                isFavorite: true,
                summary: "Reproduces it first, then fixes the real problem.",
                body: """
                What happens: {{symptom}}
                What should happen: {{expected:the obvious thing}}

                <evidence>
                {{logs_steps_or_screenshots...}}
                </evidence>

                Reproduce it first, as close as you can get to how a user hits it. If you cannot, say what you tried and what you would need, and do not guess at a fix.

                Follow it to the cause that explains all the evidence, including why it does not happen the rest of the time. Fix it where it starts, with the smallest change that makes this kind of bug hard to write again. Then show the reproduction failing before and passing after, look for the same mistake elsewhere, and tell me what you found without changing those places.
                """
            ),
            StarterPackPrompt(
                title: "Real Bugs Only",
                folder: "Engineering",
                tags: ["review", "quality"],
                isFavorite: false,
                summary: "A code review with proof and no padding.",
                body: """
                Review {{target:the changes on this branch}} for problems that would hurt someone using it.

                <intent>
                {{what_it_is_supposed_to_do:Work it out from the code, tests and history}}
                </intent>

                Read the surrounding code, not only the diff. Hunt where bugs live: states that should be impossible, work that can happen twice or out of order, failure halfway through, data at the edges, and rules the code depends on but never enforces.

                Prove each one with a failing test, a command or exact steps, and drop anything you cannot support. Order them by harm, and for each give the place, what goes wrong for whom, and the fix you would make. If the code is sound, say so in a sentence. An empty list is a good result. Change nothing yet.
                """
            ),
            StarterPackPrompt(
                title: "Polish This Screen",
                folder: "Engineering",
                tags: ["design", "ui"],
                isFavorite: false,
                summary: "Design direction specific enough to follow.",
                body: """
                Make {{screen}} feel like it was made by people who cared. It is for {{user:someone using it every day}}, and the thing they came to do is {{main_job}}.

                Look at it running before you change anything: real content, no content, far too much content, loading, failing, small window, dark mode, keyboard only. Fix what gets in the way of the main job first. A screen that needs helper text to make sense usually has a layout problem.

                Then refine hierarchy, spacing, type and motion using what the project already has. Stay away from {{avoid:gradients and glows, nested cards, icons in tinted boxes, all-caps labels, decorative pills and badges}}.

                Compare before and after side by side and keep going until you would not notice anything to fix. Show me both, and name the trade-off you made.
                """
            )
        ]
    )
}
