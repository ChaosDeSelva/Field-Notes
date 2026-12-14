import Foundation
import Testing
@testable import Fieldnotes

@Test func chunksPreserveEveryCharacter() {
    let body = String(repeating: "A sentence.\nNew line. 👩🏽‍💻 ", count: 75)
    let chunks = Grounding.chunks(body, limit: 57)
    #expect(chunks.count > 1)
    #expect(chunks.joined() == body)
    #expect(chunks.allSatisfy { !$0.isEmpty && $0.count <= 57 })
}

@Test func unsupportedQuotesAreRejected() throws {
    let source = "Mara said the demo ships Monday."
    let good = Digest(summary: "A demo is scheduled.", facts: [Fact(text: "Mara expects a Monday demo.", quote: "demo ships Monday")])
    let accepted = try Grounding.digest("```json\n" + Grounding.json(good) + "\n```", source: source)
    #expect(accepted.facts.count == 1)
    let invented = Digest(summary: "An invented delivery date.", facts: [Fact(text: "Friday", quote: "ships Friday")])
    #expect(throws: FieldnotesError.self) { try Grounding.digest(Grounding.json(invented), source: source) }
    #expect(throws: FieldnotesError.self) { try Grounding.digest("plain text", source: source) }
}

@MainActor
@Test func failedExtractionKeepsOriginalAndContinuesBatch() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let space = Workspace(root: directory, defaults: defaults) { _, input in
        if input.contains("first document") { throw FieldnotesError("test failure") }
        return try Grounding.json(Digest(summary: "Shipment.", facts: [Fact(text: "The pilot ships Thursday.", quote: "ships Thursday")]))
    }
    try space.add(title: "One", text: " first document\n")
    try space.add(title: "Two", text: "The pilot ships Thursday.")
    try await waitFor { space.notes.first(where: { $0.title == "Two" })?.analyzed == true }
    let stored = try Library(root: directory).load()
    #expect(stored.notes.count == 2)
    #expect(stored.notes.first(where: { $0.title == "One" })?.body == " first document\n")
    #expect(space.notice?.contains("test failure") == true)
    try space.add(title: "Two again", text: "The pilot ships Thursday.")
    #expect(space.notes.count == 2)
}

@MainActor
@Test func chatRetainsEvidenceAndRecoversFromFailure() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    var attempts = 0
    let space = Workspace(root: directory, defaults: defaults) { system, input in
        if system == Grounding.extractInstruction {
            return try Grounding.json(Digest(summary: "A named pilot", facts: [Fact(text: "Mica is the pilot.", quote: "Mica")]))
        }
        attempts += 1
        if attempts == 1 { throw FieldnotesError("Synthetic offline test") }
        #expect(input.contains("Mica"))
        return "The pilot is Mica [1]."
    }
    space.includeCode = false
    try space.add(title: "Pilot transcript", text: "Our pilot is Mica.")
    try await waitFor { space.notes.first?.analyzed == true }
    space.draft = "What is the pilot called?"
    space.ask()
    try await waitFor { space.chatStatus.isEmpty }
    #expect(space.chat.map(\.role) == ["user"])
    space.ask(retry: true)
    try await waitFor { space.chat.count == 2 }
    let reloaded = Workspace(root: directory, defaults: defaults)
    #expect(reloaded.chat.map(\.role) == ["user", "assistant"])
    #expect(reloaded.chat.last?.evidence.first?.label == "Pilot transcript")
    #expect(reloaded.includeCode == false)
    #expect(reloaded.chat.last?.text.contains("[1]") == true)
    let id = try #require(reloaded.notes.first?.id)
    reloaded.removeSource(id)
    #expect(reloaded.notes.isEmpty)
    #expect(reloaded.chat.count == 2)
    reloaded.clearChat()
    let store = try Library(root: directory)
    #expect(try store.load().chat.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: store.wikiPage(for: id).path))
}

@MainActor
private func waitFor(_ predicate: () -> Bool) async throws {
    for _ in 0..<300 {
        if predicate() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    throw FieldnotesError("Timed out waiting for a workspace operation.")
}

@Test func followUpResolvesThePreviousCitationAndRespectsCodeSettings() throws {
    let root = URL(fileURLWithPath: "/tmp/Code")
    let note = Evidence(label: "Meeting", text: "The migration is scheduled.")
    let code = Evidence(label: "Code/Atlas/router.swift:4-6", text: "let mode = .dual", codeRoot: root.path)
    let history = [ChatEntry(role: "assistant", text: "Atlas uses dual mode [2].", evidence: [note, code])]
    let resolved = Grounding.previousReferences(for: "Can you explain [2]?", history: history, codeRoot: root, noteLabels: ["Meeting"])
    #expect(resolved == [code])
    #expect(Grounding.previousReferences(for: "Explain source 2", history: history, codeRoot: nil, noteLabels: ["Meeting"]).isEmpty)
    #expect(Grounding.previousReferences(for: "Explain [1]", history: history, codeRoot: root, noteLabels: []).isEmpty)
    let input = try Grounding.answerInput(question: "Explain [2]", history: history, evidence: resolved)
    let json = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
    let old = try #require((json["history"] as? [[String: Any]])?.first)
    #expect(old["citationMap"] as? [String: Int] == ["2": 1])
}

@MainActor
@Test func codeStartsDisabledAndHonorsSavedChoices() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let initial = Workspace(root: directory, defaults: defaults)
    #expect(!initial.includeCode)
    initial.includeCode = true
    let reloaded = Workspace(root: directory, defaults: defaults)
    #expect(reloaded.includeCode)
    reloaded.includeCode = false
    #expect(!Workspace(root: directory, defaults: defaults).includeCode)
}

@MainActor
@Test func switchingCodeScopeProtectsDerivedAnswersAndKeepsNoteConversation() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = directory.appendingPathComponent("First", isDirectory: true)
    let other = directory.appendingPathComponent("Other", isDirectory: true)
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    var inputs: [String] = []
    let space = Workspace(root: directory.appendingPathComponent("Library"), defaults: defaults) { _, input in
        inputs.append(input)
        return inputs.count == 1 ? "Derived cobaltglass [1]." : "Current notes say Thursday [1]."
    }
    let note = SourceNote(title: "Agenda", body: "The meeting is Thursday.")
    let unrelated = SourceNote(title: "Other source", body: "cobaltglass")
    let code = Evidence(label: "First/Example.swift:1-1", text: "private fixture excerpt", codeRoot: first.path)
    let earlier = ChatEntry(role: "assistant", text: "Earlier quartzmarker [1].", evidence: [code])
    try space.update(notes: [note, unrelated], chat: [earlier])
    space.codePath = first.path
    space.includeCode = true
    space.draft = "When is the meeting?"
    space.ask()
    try await waitFor { space.chat.last?.text.contains("Derived cobaltglass") == true }
    #expect(inputs[0].contains("quartzmarker"))
    #expect(space.chat.last?.evidence.compactMap(\.codeRoot).isEmpty == true)
    #expect(space.chat.last?.codeRoots == [first.path])

    space.includeCode = false
    space.draft = "Explain the meeting in source 1"
    space.ask()
    try await waitFor { inputs.count == 2 && space.chatStatus.isEmpty }
    #expect(!inputs[1].contains("quartzmarker"))
    #expect(!inputs[1].contains("cobaltglass"))
    #expect(!inputs[1].contains("private fixture excerpt"))
    #expect(inputs[1].contains("The meeting is Thursday."))
    #expect(space.chat.last?.codeRoots == [])

    space.codePath = other.path
    space.includeCode = true
    space.draft = "Summarize the meeting"
    space.ask()
    try await waitFor { inputs.count == 3 && space.chatStatus.isEmpty }
    #expect(!inputs[2].contains("quartzmarker"))
    #expect(!inputs[2].contains("cobaltglass"))
    #expect(inputs[2].contains("Current notes say Thursday"))
    #expect(try Library(root: space.root).load().chat.first?.text == earlier.text)
}


@Test func legacyFollowupsKeepTheirCodeDependencies() throws {
    let first = FileManager.default.temporaryDirectory.appendingPathComponent("First")
    let other = first.deletingLastPathComponent().appendingPathComponent("Other")
    let note = Evidence(label: "Agenda", text: "The meeting is Thursday.")
    let code = Evidence(label: "First/Example.swift:1-1", text: "fixture line", codeRoot: first.path)
    let earlier = ChatEntry(role: "assistant", text: "Earlier code answer.", evidence: [code])
    let followup = ChatEntry(role: "assistant", text: "Inferred from the earlier answer.", evidence: [note])
    let original = [earlier, followup]
    #expect(Grounding.scopedHistory(original, codeRoot: first, noteLabels: ["Agenda"]).map(\.text) == original.map(\.text))
    #expect(Grounding.scopedHistory(original, codeRoot: other, noteLabels: ["Agenda"]).allSatisfy { $0.text.isEmpty })
    #expect(Grounding.scopedHistory(original, codeRoot: nil, noteLabels: ["Agenda"]).allSatisfy { $0.text.isEmpty })
}
