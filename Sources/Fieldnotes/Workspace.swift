import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SectionID { case library, wiki, chat }

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var notes: [SourceNote] = []
    @Published private(set) var chat: [ChatEntry] = []
    @Published var section = SectionID.library
    @Published var selected: UUID?
    @Published var notice: String?
    @Published var showPaste = false
    @Published var showSettings = false
    @Published var draft = ""
    @Published private(set) var workingNote: UUID?
    @Published private(set) var importStatus = ""
    @Published private(set) var chatStatus = ""
    @Published var subscription = "Check your connection"
    @Published var checkingSubscription = false
    @Published var codePath: String {
        didSet {
            defaults.set(codePath, forKey: "codePath")
            if codePath != oldValue { stopAnswer() }
        }
    }
    @Published var includeCode: Bool {
        didSet {
            defaults.set(includeCode, forKey: "includeCode")
            if includeCode != oldValue { stopAnswer() }
        }
    }

    private let defaults: UserDefaults
    let root: URL
    private var library: Library?
    private var queue: [UUID] = []
    private var job: Task<Void, Never>?
    private var activeExtraction: Task<Void, Error>?
    private var answerJob: Task<Void, Never>?
    private let complete: (String, String) async throws -> String
    let codeHome = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Code")

    init(root: URL = Library.defaultRoot, defaults: UserDefaults = .standard,
         complete: @escaping (String, String) async throws -> String = { try await Claude.complete(system: $0, input: $1) }) {
        self.root = root
        self.defaults = defaults
        self.complete = complete
        codePath = defaults.string(forKey: "codePath") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Code").path
        includeCode = defaults.bool(forKey: "includeCode")
        do {
            let store = try Library(root: root)
            let saved = try store.load()
            notes = saved.notes
            chat = saved.chat
            library = store
        } catch {
            notice = "Couldn’t open the library. " + error.localizedDescription
        }
    }

    func update(notes nextNotes: [SourceNote], chat nextChat: [ChatEntry]) throws {
        guard let library else { throw FieldnotesError("Your library could not be opened. Reopen Fieldnotes after checking its folder.") }
        try library.save(notes: nextNotes, chat: nextChat)
        notes = nextNotes
        chat = nextChat
    }

    func add(title: String, text: String) throws {
        let body = text
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FieldnotesError("Add some text to this source first.") }
        if let existing = notes.first(where: { $0.body == body }) {
            selected = existing.id
            section = .library
            if !existing.analyzed { generate(existing.id) }
            return
        }
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = String((body.split(whereSeparator: { $0.isNewline }).first ?? "Untitled note").prefix(80))
        let note = SourceNote(id: UUID(), title: cleanedTitle.isEmpty ? fallback : cleanedTitle,
                              body: body, created: Date(), facts: [], summary: "", analyzed: false)
        try update(notes: [note] + notes, chat: chat)
        selected = note.id
        section = .library
        generate(note.id)
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Import notes or transcripts"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Library.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    func importFiles(_ urls: [URL]) {
        Task {
            var failures: [String] = []
            for url in urls {
                do {
                    let text = try await Task.detached(priority: .userInitiated) { try Library.readFile(url) }.value
                    try add(title: url.deletingPathExtension().lastPathComponent, text: text)
                } catch { failures.append("\(url.lastPathComponent) — \(error.localizedDescription)") }
            }
            if !failures.isEmpty { notice = failures.joined(separator: "\n") }
        }
    }

    func generate(_ id: UUID) {
        guard !queue.contains(id), workingNote != id else { return }
        queue.append(id)
        guard job == nil else { return }
        job = Task {
            defer { workingNote = nil; job = nil; importStatus = "" }
            var failures: [String] = []
            while !queue.isEmpty {
                let next = queue.removeFirst()
                guard let note = notes.first(where: { $0.id == next }) else { continue }
                workingNote = next
                let extraction = Task { try await extract(note) }
                activeExtraction = extraction
                do { try await extraction.value }
                catch where extraction.isCancelled {}
                catch {
                    failures.append("\(note.title) — \(error.localizedDescription)")
                    notice = failures.joined(separator: "\n")
                }
                activeExtraction = nil
            }
        }
    }

    private func extract(_ note: SourceNote) async throws {
        var summaries: [String] = []
        var facts: [Fact] = []
        var seen: Set<String> = []
        var topics: [String] = []
        let known = Array(Set(notes.flatMap { $0.topics ?? [] })).sorted().prefix(80)
        struct SourceInput: Encodable { let title, text: String; let existingTopics: [String] }
        let parts = Grounding.chunks(note.body)
        for (offset, part) in parts.enumerated() {
            try Task.checkCancellation()
            guard notes.contains(where: { $0.id == note.id }) else { return }
            importStatus = parts.count > 1 ? "Reading part \(offset + 1) of \(parts.count)" : "Extracting facts"
            let payload = try Grounding.json(SourceInput(title: note.title, text: part, existingTopics: Array(known)))
            let response = try await complete(Grounding.extractInstruction, payload)
            try Task.checkCancellation()
            let result = try Grounding.digest(response, source: part)
            summaries.append(result.summary)
            for candidate in result.topics ?? [] {
                let name = Grounding.normalized(candidate)
                guard !name.isEmpty, name.count <= 64, topics.count < 8,
                      !topics.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
                topics.append(known.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) ?? name)
            }
            for fact in result.facts where seen.insert(Grounding.normalized(fact.text).lowercased()).inserted {
                facts.append(fact)
            }
        }
        guard let i = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var revised = notes
        revised[i] = SourceNote(id: note.id, title: note.title, body: note.body, created: note.created,
                                facts: facts, summary: summaries.joined(separator: "\n\n"), analyzed: true, topics: topics)
        try update(notes: revised, chat: chat)
    }

    func ask(retry: Bool = false) {
        guard answerJob == nil else { return }
        let previous = retry && chat.last?.role == "user" ? Array(chat.dropLast()) : chat
        let question = ((retry ? chat.last?.text : draft) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard question.count <= 12_000 else { notice = "Keep your question under 12,000 characters. Longer material can be added as a source."; return }
        let folder = includeCode ? URL(fileURLWithPath: codePath, isDirectory: true) : nil
        let sources = notes.map { note in
            let digest = ([note.summary] + note.facts.map { "• " + $0.text + " — “" + $0.quote + "”" }).joined(separator: "\n")
            let text = note.analyzed ? "Wiki digest\n" + digest + "\n\nOriginal source\n" + note.body : note.body
            return Evidence(label: note.title, text: text)
        }
        do {
            if !retry {
                try update(notes: notes, chat: chat + [ChatEntry(id: UUID(), role: "user", text: question, evidence: [])])
                draft = ""
            }
        } catch { notice = error.localizedDescription; return }
        chatStatus = "Finding relevant sources…"
        answerJob = Task {
            defer { chatStatus = ""; answerJob = nil }
            do {
                let noteLabels = Set(sources.map(\.label))
                func context(in root: URL?) async throws -> (history: [ChatEntry], refs: [Evidence]) {
                    let history = Grounding.scopedHistory(previous, codeRoot: root, noteLabels: noteLabels)
                    let recent = history.suffix(4).map { String($0.text.prefix(800)) }.joined(separator: "\n")
                    let pinned = Grounding.previousReferences(for: question, history: previous, codeRoot: root, noteLabels: noteLabels)
                    let matches = try await Retrieval.context(question: question, history: recent, notes: sources, codeRoot: root)
                    return (history, pinned + matches.filter { !pinned.contains($0) })
                }
                let (history, refs): ([ChatEntry], [Evidence])
                do {
                    (history, refs) = try await context(in: folder)
                } catch let error as RetrievalError {
                    notice = error.localizedDescription + " This answer uses the library only."
                    (history, refs) = try await context(in: nil)
                }
                try Task.checkCancellation()
                let answer: String
                if refs.isEmpty {
                    answer = "I couldn’t find a matching excerpt for this question. Try a project, filename, or phrase from your notes, or add a source that covers it."
                } else {
                    chatStatus = "Claude is reading \(refs.count) \(refs.count == 1 ? "excerpt" : "excerpts")…"
                    let input = try Grounding.answerInput(question: question, history: history, evidence: refs)
                    answer = try await complete(Grounding.answerInstruction, input)
                }
                try Task.checkCancellation()
                let roots = refs.isEmpty ? [] : Set(refs.compactMap(\.codeRoot) + history.flatMap { $0.codeRoots ?? [] }).sorted()
                let entry = ChatEntry(id: UUID(), role: "assistant", text: answer, evidence: refs, codeRoots: roots)
                try update(notes: notes, chat: chat + [entry])
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
    }

    func pauseAnalysis() { activeExtraction?.cancel() }

    func removeSource(_ id: UUID) {
        do {
            try update(notes: notes.filter { $0.id != id }, chat: chat)
            queue.removeAll { $0 == id }
            if workingNote == id { pauseAnalysis() }
            selected = nil
        } catch { notice = error.localizedDescription }
    }

    func clearChat() {
        guard answerJob == nil else { return }
        do { try update(notes: notes, chat: []) }
        catch { notice = error.localizedDescription }
    }

    func stopAnswer() { answerJob?.cancel() }

    func chooseCodeFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose the code folder for chat"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { codePath = url.path; includeCode = true }
    }

    func checkSubscription() {
        guard !checkingSubscription else { return }
        checkingSubscription = true
        Task {
            defer { checkingSubscription = false }
            do { subscription = try await Claude.subscriptionStatus() }
            catch { subscription = error.localizedDescription }
        }
    }

    func showWiki() {
        guard let library else { return }
        do {
            if !FileManager.default.fileExists(atPath: library.wikiIndex.path) {
                try update(notes: notes, chat: chat)
            }
            NSWorkspace.shared.activateFileViewerSelecting([library.wikiIndex])
        } catch { notice = error.localizedDescription }
    }
}
