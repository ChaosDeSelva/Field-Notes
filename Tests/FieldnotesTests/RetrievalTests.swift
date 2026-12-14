import Foundation
import Testing
@testable import Fieldnotes

struct RetrievalTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ content: String, _ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func searchesLongNotesAndNamedProjectWithLiveLines() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "Moonlight/Sources/Expiry.swift"
        let prefix = (1...44).map { _ in "// plan" }.joined(separator: "\n")
        try write(prefix + "\nlet expiryWindow = 300", path, in: root)
        try write("expiryWindow belongs to another app", "Sunlight/Sources/Expiry.swift", in: root)
        let text = String(repeating: "first agenda ", count: 800) + "We agreed the expiryWindow is five minutes."
        let notes = [Evidence(label: "Transcript", text: text)]
        let refs = try await Retrieval.context(question: "What is Moonlight’s expiryWindow?", history: "", notes: notes, codeRoot: root)
        #expect(refs.contains { $0.label == "Transcript" && $0.text.contains("five minutes") })
        #expect(refs.contains { $0.label.hasSuffix("Moonlight/Sources/Expiry.swift:45-45") && $0.text.contains("= 300") })
        #expect(!refs.contains { $0.label.contains("Sunlight") })
        #expect(refs.first { $0.label == "Transcript" }?.codeRoot == nil)
        #expect(refs.first { $0.label.contains("Moonlight/") }?.codeRoot == root.standardizedFileURL.path)
        try write("let expiryWindow = 600", path, in: root)
        let followUp = try await Retrieval.context(question: "What is it now?", history: "Moonlight expiryWindow", notes: [], codeRoot: root)
        #expect(followUp.contains { $0.text.contains("= 600") })
        #expect(!followUp.contains { $0.label.contains("Sunlight") })
    }

    @Test func excludesSecretBinaryGeneratedAndLinkedFiles() async throws {
        let root = try directory()
        let outside = try directory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        try write("cobalt good", "Project/Notes.md", in: root)
        try write("cobalt hidden", "Project/.config/Hush.md", in: root)
        try write("cobalt generated", "Project/node_modules/example/module.ts", in: root)
        try write("cobalt plain", "Project/secrets.txt", in: root)
        try write("cobalt\n-----BEGIN PRIVATE KEY-----", "Project/Example.swift", in: root)
        try write("cobalt\u{0}binary", "Project/Odd.swift", in: root)
        try write("cobalt external", "Away.md", in: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Project/External"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Project/Link.md"), withDestinationURL: outside.appendingPathComponent("Away.md"))
        let refs = try await Retrieval.context(question: "cobalt", history: "", notes: [], codeRoot: root)
        #expect(refs.map(\.text) == ["cobalt good"])
    }

    @Test func noteOnlyRetrievalWorksWithoutCheckout() async throws {
        let notes = [Evidence(label: "Launch", text: "Met yesterday."), Evidence(label: "Sync", text: "Nimbus ships Tuesday.")]
        let refs = try await Retrieval.context(question: "When does Nimbus ship?", history: "", notes: notes, codeRoot: nil)
        #expect(refs == [notes[1]])
        let overview = try await Retrieval.context(question: "Summarize my notes", history: "", notes: notes, codeRoot: nil)
        #expect(Set(overview) == Set(notes))
        let noMatch = try await Retrieval.context(question: "Who owns Aster?", history: "", notes: notes, codeRoot: nil)
        #expect(noMatch.isEmpty)
    }

    @Test func combinesDistantPassagesFromOneSource() async throws {
        let middle = String(repeating: "Other business.\n", count: 430)
        let body = "Aster requires approval from Finance.\n" + middle + "\nNimbus is owned by Sales."
        let refs = try await Retrieval.context(question: "Compare Aster and Nimbus", history: "",
                                               notes: [Evidence(label: "Meeting", text: body)], codeRoot: nil)
        #expect(refs.count == 1)
        #expect(refs.first?.text.contains("Finance") == true)
        #expect(refs.first?.text.contains("Sales") == true)
        #expect((refs.first?.text.count ?? 0) < body.count)
    }

    @Test func reportsUnavailableCodeFolder() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        await #expect(throws: RetrievalError.self) {
            _ = try await Retrieval.context(question: "Aster", history: "", notes: [], codeRoot: missing)
        }
    }
}
