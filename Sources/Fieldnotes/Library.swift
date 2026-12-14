import AppKit
import Foundation
import PDFKit

struct Fact: Codable, Hashable, Sendable {
    var text: String
    var quote: String
}

struct SourceNote: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var body: String
    var created = Date()
    var facts: [Fact] = []
    var summary = ""
    var analyzed = false
    var topics: [String]? = nil
}

struct ChatEntry: Codable, Identifiable, Sendable {
    var id = UUID()
    var role: String
    var text: String
    var evidence: [Evidence] = []
    var codeRoots: [String]? = nil
}

struct Library: Sendable {
    private struct Record {
        var note: SourceNote
        var revision: UUID
    }

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var records: [UUID: Record]?
    }

    private struct Snapshot: Codable {
        var version = 2
        var revisions: [UUID]
        var chat: [ChatEntry]
    }

    private struct Version: Decodable {
        var version: Int
    }

    private struct LegacySnapshot: Decodable {
        var notes: [SourceNote]
        var chat: [ChatEntry]
    }

    enum LibraryError: LocalizedError, Equatable {
        case missingSnapshot, duplicateNote, newerVersion, unsupported, tooLarge, noText, unreadable, lockedPDF, notAFile

        var errorDescription: String? {
            switch self {
            case .missingSnapshot: return "The library database is missing. Your source copies and wiki are still in the library folder. Restore library.json, or move the folder aside to start a new library."
            case .duplicateNote: return "The library contains duplicate note identifiers. Restore a recent copy of the library."
            case .newerVersion: return "This library was saved by a newer version of Fieldnotes. Open it with that version."
            case .unsupported: return "Choose a plain text, Markdown, SRT, VTT, RTF, DOCX, or PDF file."
            case .tooLarge: return "This file exceeds 16 MB. Split it into smaller notes and try again."
            case .noText: return "No readable text was found. For scanned pages, run text recognition or paste the transcript."
            case .unreadable: return "Fieldnotes couldn’t read the text. Try exporting the document as UTF-8 plain text."
            case .lockedPDF: return "This PDF is locked. Import an unlocked copy."
            case .notAFile: return "Choose individual notes or transcripts to import."
            }
        }
    }

    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Fieldnotes", isDirectory: true)
    }

    static let supportedExtensions: Set<String> = ["txt", "text", "log", "md", "markdown", "srt", "vtt", "rtf", "pdf", "docx"]
    private static let importLimit = 16 * 1024 * 1024

    private let cache = Cache()
    let root: URL
    var wikiIndex: URL { root.appendingPathComponent("Wiki/index.md") }
    private var pages: URL { root.appendingPathComponent("Wiki/Pages", isDirectory: true) }
    private var sources: URL { root.appendingPathComponent("Sources", isDirectory: true) }
    private var recordsDirectory: URL { root.appendingPathComponent("Records", isDirectory: true) }
    private var snapshot: URL { root.appendingPathComponent("library.json") }

    init(root: URL) throws {
        self.root = root
        for directory in [root, pages, sources, recordsDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    func wikiPage(for id: UUID) -> URL { pages.appendingPathComponent("\(id.uuidString).md") }

    func load() throws -> (notes: [SourceNote], chat: [ChatEntry]) {
        try cache.lock.withLock {
            cache.records = nil
            let data: Data
            do {
                data = try Data(contentsOf: snapshot)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                for directory in [sources, pages, recordsDirectory] {
                    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    if files.contains(where: { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }) {
                        throw LibraryError.missingSnapshot
                    }
                }
                try saveLocked(notes: [], chat: [])
                return ([], [])
            }
            let decoder = JSONDecoder()
            let version = try decoder.decode(Version.self, from: data).version
            if version == 1 {
                let legacy = try decoder.decode(LegacySnapshot.self, from: data)
                try saveLocked(notes: legacy.notes, chat: legacy.chat)
                return (legacy.notes, legacy.chat)
            }
            guard version == 2 else { throw LibraryError.newerVersion }
            let state = try decoder.decode(Snapshot.self, from: data)
            let notes = try state.revisions.map { revision in
                try decoder.decode(SourceNote.self, from: Data(contentsOf: recordFile(revision)))
            }
            var records: [UUID: Record] = [:]
            for (note, revision) in zip(notes, state.revisions) {
                guard records[note.id] == nil else { throw LibraryError.duplicateNote }
                records[note.id] = Record(note: note, revision: revision)
                try writeWikiPage(note)
            }
            try writeIndex(notes)
            try pruneExports(keeping: Set(records.keys))
            pruneOldRecords(keeping: Set(state.revisions))
            cache.records = records
            return (notes, state.chat)
        }
    }

    func save(notes: [SourceNote], chat: [ChatEntry]) throws {
        try cache.lock.withLock {
            do {
                try saveLocked(notes: notes, chat: chat)
            } catch {
                cache.records = nil
                throw error
            }
        }
    }

    private func recordFile(_ revision: UUID) -> URL {
        recordsDirectory.appendingPathComponent("\(revision.uuidString).json")
    }

    private func saveLocked(notes: [SourceNote], chat: [ChatEntry]) throws {
        let encoder = JSONEncoder()
        var next: [UUID: Record] = [:]
        var revisions: [UUID] = []
        let previous = cache.records ?? [:]
        var wikiChanged = cache.records == nil || notes.count != previous.count
        for note in notes {
            guard next[note.id] == nil else { throw LibraryError.duplicateNote }
            let record: Record
            if let existing = previous[note.id], existing.note == note {
                record = existing
            } else {
                record = Record(note: note, revision: UUID())
                try encoder.encode(note).write(to: recordFile(record.revision), options: .atomic)
                try writeWikiPage(note)
                wikiChanged = true
            }
            next[note.id] = record
            revisions.append(record.revision)
        }
        if wikiChanged {
            try writeIndex(notes)
            try pruneExports(keeping: Set(next.keys))
        }
        // The manifest commits the ordered note revisions and chat together after their files are ready.
        try encoder.encode(Snapshot(revisions: revisions, chat: chat)).write(to: snapshot, options: .atomic)
        cache.records = next
        if wikiChanged { pruneOldRecords(keeping: Set(revisions)) }
    }

    private func pruneOldRecords(keeping revisions: Set<UUID>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: recordsDirectory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "json" {
            if let revision = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !revisions.contains(revision) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func writeWikiPage(_ note: SourceNote) throws {
        let id = note.id.uuidString
        let title = Self.inline(note.title)
        let summary = Self.inline(note.summary)
        var page = ["# \(title)", "", "[Wiki index](../index.md) · [Original text](../../Sources/\(id).txt)", ""]
        if !summary.isEmpty { page += [summary, ""] }
        if !note.facts.isEmpty {
            page += ["## Facts", ""]
            for fact in note.facts {
                page += ["- \(Self.inline(fact.text))", ""]
                let lines = fact.quote.components(separatedBy: .newlines)
                page += lines.map { "  > " + Self.inline($0) }
                page.append("")
            }
        } else if !note.analyzed {
            page += ["Awaiting analysis.", ""]
        }
        try writeIfChanged(Data(note.body.utf8), to: sources.appendingPathComponent("\(id).txt"))
        try writeIfChanged(Data(page.joined(separator: "\n").utf8), to: wikiPage(for: note.id))
    }

    private func writeIndex(_ notes: [SourceNote]) throws {
        var index = ["# Fieldnotes", ""]
        let ordered = notes.sorted { ($0.created, $0.id.uuidString) > ($1.created, $1.id.uuidString) }
        let groups = Dictionary(grouping: ordered.flatMap { note in
            Set((note.topics ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .filter { !$0.isEmpty }.map { (topic: $0, note: note) }
        }, by: { $0.topic.lowercased() })
        if !groups.isEmpty {
            index += ["## Topics", ""]
            for key in groups.keys.sorted() {
                guard let items = groups[key], let first = items.first else { continue }
                index += ["### \(Self.inline(first.topic))", ""]
                var listed: Set<UUID> = []
                for item in items where listed.insert(item.note.id).inserted {
                    index.append("- [\(Self.inline(item.note.title))](Pages/\(item.note.id.uuidString).md)")
                }
                index.append("")
            }
            index += ["## All sources", ""]
        }
        for note in ordered {
            let id = note.id.uuidString
            let title = Self.inline(note.title)
            index.append("- [\(title)](Pages/\(id).md)")
            let preview = note.summary.count > 190 ? String(note.summary.prefix(187)) + "…" : note.summary
            if !preview.isEmpty { index.append("  \(Self.inline(preview))") }
        }
        if notes.isEmpty { index.append("Imported notes and transcripts will appear here.") }
        try writeIfChanged(Data((index.joined(separator: "\n") + "\n").utf8), to: wikiIndex)
    }

    private func writeIfChanged(_ data: Data, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path),
           try Data(contentsOf: url, options: .mappedIfSafe) == data { return }
        try data.write(to: url, options: .atomic)
    }

    private func pruneExports(keeping ids: Set<UUID>) throws {
        for (folder, ext) in [(pages, "md"), (sources, "txt")] {
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                let name = file.deletingPathExtension().lastPathComponent
                if file.pathExtension == ext, let id = UUID(uuidString: name), !ids.contains(id),
                   try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                    try FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    private static func inline(_ value: String) -> String {
        let special: Set<Character> = ["\\", "*", "_", "[", "]", "<", ">", "`", "#", "|", "!"]
        let singleLine = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return singleLine.map { special.contains($0) ? "\\" + String($0) : String($0) }.joined()
    }

    static func readFile(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw LibraryError.notAFile }
        guard (values.fileSize ?? 0) <= importLimit else { throw LibraryError.tooLarge }
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw LibraryError.unsupported }

        let text: String
        switch ext {
        case "pdf":
            guard let document = PDFDocument(url: url) else { throw LibraryError.unreadable }
            guard !document.isLocked else { throw LibraryError.lockedPDF }
            text = document.string ?? ""
        case "rtf", "docx":
            let type: NSAttributedString.DocumentType = ext == "rtf" ? .rtf : .officeOpenXML
            text = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil).string
        default:
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= importLimit else { throw LibraryError.tooLarge }
            let encoding: String.Encoding
            if data.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
                encoding = .utf32
            } else if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
                encoding = .utf16
            } else {
                encoding = .utf8
            }
            guard let decoded = String(data: data, encoding: encoding) ?? String(data: data, encoding: .windowsCP1252),
                  !decoded.contains("\0") else { throw LibraryError.unreadable }
            text = decoded.hasPrefix("\u{feff}") ? String(decoded.dropFirst()) : decoded
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LibraryError.noText }
        guard text.utf8.count <= importLimit else { throw LibraryError.tooLarge }
        return text
    }
}
