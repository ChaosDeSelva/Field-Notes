import AppKit
import CoreText
import Foundation
import Testing
@testable import Fieldnotes

struct LibraryTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func savesSourceChatAndLinkedWiki() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let source = SourceNote(title: "Release [notes]", body: "Alice: Freeze is Friday.\n", facts: [
            Fact(text: "Alice says the freeze is Friday.", quote: "Freeze is Friday.")
        ], summary: "The release date is set.", analyzed: true)
        let chat = ChatEntry(role: "assistant", text: "Friday [1].",
                             evidence: [Evidence(label: source.title, text: source.body)])
        try library.save(notes: [source], chat: [chat])
        let state = try Library(root: root).load()
        #expect(state.notes == [source])
        #expect(state.chat.first?.id == chat.id)
        #expect(state.chat.first?.evidence.first?.text == source.body)
        let index = try String(contentsOf: library.wikiIndex, encoding: .utf8)
        #expect(index.contains("Pages/\(source.id.uuidString).md"))
        #expect(index.contains("Release \\[notes\\]"))
        let page = try String(contentsOf: library.wikiPage(for: source.id), encoding: .utf8)
        #expect(page.contains("Alice says the freeze is Friday."))
        #expect(page.contains("> Freeze is Friday."))
        let path = "../../Sources/\(source.id.uuidString).txt"
        #expect(page.contains(path))
        let original = library.wikiPage(for: source.id).deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
        #expect(try String(contentsOf: original, encoding: .utf8) == source.body)

        try FileManager.default.removeItem(at: library.wikiPage(for: source.id))
        _ = try library.load()
        #expect(FileManager.default.fileExists(atPath: library.wikiPage(for: source.id).path))
        let modified = Date(timeIntervalSince1970: 12345)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: original.path)
        try library.save(notes: [source], chat: [])
        let originalDate = try FileManager.default.attributesOfItem(atPath: original.path)[.modificationDate] as? Date
        #expect(originalDate == modified)
        try library.save(notes: [], chat: [])
        #expect(!FileManager.default.fileExists(atPath: original.path))
        #expect(!FileManager.default.fileExists(atPath: library.wikiPage(for: source.id).path))
    }

    @Test func malformedLibraryPreservesExports() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let source = SourceNote(title: "Proposal", body: "The proposal is open.")
        try library.save(notes: [source], chat: [])
        let damaged = Data("invalid".utf8)
        try damaged.write(to: root.appendingPathComponent("library.json"))
        #expect(throws: (any Error).self) { try library.load() }
        #expect(try Data(contentsOf: root.appendingPathComponent("library.json")) == damaged)
        #expect(FileManager.default.fileExists(atPath: library.wikiPage(for: source.id).path))
        try FileManager.default.removeItem(at: root.appendingPathComponent("library.json"))
        #expect(throws: Library.LibraryError.missingSnapshot) { try library.load() }
        #expect(FileManager.default.fileExists(atPath: library.wikiPage(for: source.id).path))
    }

    @Test func groupsTopicsAndReusesRecordsDuringChat() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let first = SourceNote(title: "Kickoff", body: "The project begins.", topics: ["Migration"])
        let second = SourceNote(title: "Follow-up", body: "Cutover is scheduled.", topics: ["migration", "Operations"])
        try library.save(notes: [first, second], chat: [])
        let index = try String(contentsOf: library.wikiIndex, encoding: .utf8)
        let topics = try #require(index.components(separatedBy: "## All sources").first)
        let migration = try #require(topics.components(separatedBy: "### migration").last)
        #expect(migration.contains("Pages/\(first.id.uuidString).md"))
        #expect(migration.contains("Pages/\(second.id.uuidString).md"))
        let records = root.appendingPathComponent("Records")
        let before = try Set(FileManager.default.contentsOfDirectory(atPath: records.path))
        try library.save(notes: [first, second], chat: [ChatEntry(role: "user", text: "When is cutover?")])
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: records.path)) == before)
        let manifest = try String(contentsOf: root.appendingPathComponent("library.json"), encoding: .utf8)
        #expect(!manifest.contains(first.body))
        #expect(manifest.contains("When is cutover?"))
        let reloaded = try library.load()
        #expect(reloaded.notes == [first, second])
    }

    @Test func importsPlainTextWithoutLosingTimecodesOrUnicode() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let transcript = "1\n00:00:04,000 --> 00:00:06,000\nCam: Café at noon.\n"
        let url = root.appendingPathComponent("meeting.SRT")
        try transcript.write(to: url, atomically: true, encoding: .utf16)
        #expect(try Library.readFile(url) == transcript)
        let utf8 = Data([0xEF, 0xBB, 0xBF]) + Data(transcript.utf8)
        try utf8.write(to: url)
        #expect(try Library.readFile(url) == transcript)
        try Data("  \n".utf8).write(to: url)
        #expect(throws: Library.LibraryError.noText) { try Library.readFile(url) }
        let unknown = root.appendingPathComponent("meeting.mp3")
        try Data("wrong type".utf8).write(to: unknown)
        #expect(throws: Library.LibraryError.unsupported) { try Library.readFile(unknown) }
    }

    @Test func importsRichTextAndWordText() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let message = "Dana reviewed the release schedule."
        let string = NSAttributedString(string: message)
        let range = NSRange(location: 0, length: string.length)
        for (ext, type) in [("rtf", NSAttributedString.DocumentType.rtf), ("docx", .officeOpenXML)] {
            let url = root.appendingPathComponent("meeting.\(ext)")
            let bytes = try string.data(from: range, documentAttributes: [.documentType: type])
            try bytes.write(to: url)
            #expect(try Library.readFile(url).contains(message))
        }
    }

    @Test func importsSearchablePDFText() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("notes.pdf")
        var page = CGRect(x: 0, y: 0, width: 400, height: 200)
        let consumer = try #require(CGDataConsumer(url: url as CFURL))
        let pdf = try #require(CGContext(consumer: consumer, mediaBox: &page, nil))
        pdf.beginPDFPage(nil)
        pdf.textPosition = CGPoint(x: 20, y: 120)
        let line = NSAttributedString(string: "The freeze is Friday.", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        CTLineDraw(CTLineCreateWithAttributedString(line), pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        #expect(try Library.readFile(url).contains("The freeze is Friday."))
    }
}
