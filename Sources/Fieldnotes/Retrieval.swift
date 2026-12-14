import Darwin
import Foundation

struct Evidence: Codable, Hashable, Sendable {
    let label: String
    let text: String
    var codeRoot: String? = nil
}

enum RetrievalError: LocalizedError {
    case codeRootUnavailable(URL)

    var errorDescription: String? {
        switch self {
        case .codeRootUnavailable(let url):
            return "Fieldnotes couldn’t read the code folder at " + url.path + ". Choose an available folder in Settings."
        }
    }
}

enum Retrieval {
    private struct Hit {
        var evidence: Evidence
        var score: Int
        var position: Int
    }

    private struct Query {
        let question: [String]
        let history: [String]
        let isOverview: Bool

        init(_ question: String, _ history: String) {
            let questionTerms = Self.terms(in: question, limit: 22)
            self.question = questionTerms
            let overviewWords: Set<String> = ["overall", "overview", "everything", "across", "summary", "summaries",
                                              "library", "wiki", "knowledge", "base", "highlights", "themes", "key",
                                              "points", "recap", "main", "facts", "decisions", "summarise", "materials"]
            isOverview = questionTerms.isEmpty || questionTerms.allSatisfy(overviewWords.contains)
            self.history = Self.terms(in: String(history.suffix(1_200)), limit: 14)
                .filter { !questionTerms.contains($0) }
        }

        private static func terms(in text: String, limit: Int) -> [String] {
            let ignored: Set<String> = [
                "a", "about", "after", "all", "an", "and", "any", "are", "as", "ask", "assistant",
                "at", "be", "based", "been", "but", "by", "can", "code", "could", "data", "did",
                "do", "does", "explain", "file", "files", "find", "for", "from", "give", "have",
                "how", "in", "into", "is", "it", "its", "know", "like", "local", "me", "more",
                "my", "note", "notes", "of", "on", "or", "our", "please", "project", "projects",
                "repo", "repository", "say", "show", "so", "some", "source", "summarize", "tell",
                "that", "the", "their", "them", "there", "these", "they", "this", "to", "transcript",
                "use", "user", "using", "was", "we", "what", "when", "where", "which", "who",
                "why", "will", "with", "work", "works", "would", "you"
            ]
            var seen = Set<String>()
            var result = [String]()
            for word in text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) {
                if word.count >= 2 && !ignored.contains(word) && seen.insert(word).inserted {
                    result.append(word)
                    if result.count == limit { break }
                }
            }
            return result
        }

        func score(_ lowercased: String) -> Int {
            question.reduce(0) { $0 + (lowercased.contains($1) ? 5 : 0) }
                + history.reduce(0) { $0 + (lowercased.contains($1) ? 1 : 0) }
        }
    }

    static func context(question: String, history: String, notes: [Evidence], codeRoot: URL?) async throws -> [Evidence] {
        let query = Query(question, history)
        var noteHits = [Hit]()
        for note in notes {
            try Task.checkCancellation()
            let titleScore = query.score(note.label.lowercased()) * 2
            let pieces = excerpts(in: note.text, query: query, label: note.label, base: titleScore, code: false)
            if var primary = pieces.first {
                let ordered = pieces.sorted { $0.position < $1.position }
                primary.evidence = Evidence(label: note.label, text: ordered.map { $0.evidence.text }.joined(separator: "\n\n[…]\n\n"))
                noteHits.append(primary)
            }
        }
        noteHits.sort { $0.score > $1.score }
        let matchedNotes = noteHits.filter { $0.score > 0 }

        func selectNotes() -> [Evidence] {
            let selected = matchedNotes.isEmpty && query.isOverview ? noteHits : matchedNotes
            var budget = 26_000
            var chosen = [Evidence]()
            for hit in selected.prefix(12) {
                let cost = hit.evidence.text.utf8.count
                if cost <= budget {
                    chosen.append(hit.evidence)
                    budget -= cost
                }
            }
            return chosen
        }
        guard let root = codeRoot else { return selectNotes() }

        let noteHints = matchedNotes.prefix(3).map { $0.evidence.label + " " + $0.evidence.text }
        let candidates = try await CodeCatalog.shared.files(root: root, question: question, history: history,
                                                             noteHints: noteHints.joined(separator: " "))
        var paths = candidates.map { candidate in
            (candidate, query.score(candidate.relative.lowercased()) * 3 + candidate.priority)
        }
        paths.sort { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.relative < rhs.0.relative : lhs.1 > rhs.1
        }

        var codeHits = [Hit]()
        var remainingBytes = 18 * 1_024 * 1_024
        for (candidate, _) in paths.prefix(380) {
            try Task.checkCancellation()
            guard remainingBytes > 0 else { break }
            guard let data = readRegularFile(candidate.relative, below: root, maxBytes: min(384 * 1_024, remainingBytes)) else { continue }
            remainingBytes -= data.count
            guard !data.contains(0), let source = String(data: data, encoding: .utf8),
                  !containsCredential(source) else { continue }
            let base = query.score(candidate.relative.lowercased()) + candidate.projectMatch
            let label = root.lastPathComponent + "/" + candidate.relative
            let hits = excerpts(in: source, query: query, label: label, base: base, code: true)
            if let hit = hits.first, hit.score > 0 { codeHits.append(hit) }
        }
        codeHits.sort { $0.score > $1.score }
        var result = selectNotes()
        result += codeHits.prefix(7).map {
            Evidence(label: $0.evidence.label, text: $0.evidence.text, codeRoot: root.standardizedFileURL.path)
        }
        return result
    }

    private static func excerpts(in text: String, query: Query, label: String, base: Int, code: Bool) -> [Hit] {
        var best = [Hit]()
        var block = ""
        let maxLength = code ? 2_200 : 1_600
        var firstLine = 1
        var lastLine = 1
        func flush() {
            let clean = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                let bodyScore = query.score(clean.lowercased()) * 2
                let score = base + bodyScore
                let reference = code ? "\(label):\(firstLine)-\(lastLine)" : label
                let hit = Hit(evidence: Evidence(label: reference, text: clean), score: score, position: firstLine)
                let limit = !code && bodyScore > 0 ? 2 : 1
                if best.count < limit || score > (best.last?.score ?? -1) {
                    if !best.contains(where: { $0.evidence.text == clean }) {
                        best.append(hit)
                        best.sort { $0.score > $1.score }
                        if best.count > limit { best.removeLast() }
                    }
                }
            }
            block = ""
        }
        for (offset, line) in text.components(separatedBy: "\n").enumerated() {
            var rest = line[...]
            repeat {
                let piece = rest.prefix(1_550)
                if !block.isEmpty && (block.utf8.count + piece.utf8.count > maxLength || (code && offset + 1 - firstLine >= 22)) {
                    flush()
                }
                if block.isEmpty { firstLine = offset + 1 } else { block += "\n" }
                block += piece
                lastLine = offset + 1
                rest = rest.dropFirst(piece.count)
            } while !rest.isEmpty
        }
        flush()
        let matches = best.filter { $0.score > base }
        return matches.isEmpty ? Array(best.prefix(1)) : matches
    }

    private static let sensitiveContent = try! NSRegularExpression(
        pattern: #"(?im)-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|\b(?:gh[pousr]_|github_pat_|sk-ant-|xox[baprs]-)[A-Za-z0-9_-]{12,}|\b(?:password|passwd|api[_-]?key|client[_-]?secret|access[_-]?token)\s*[:=]\s*["'][^"'\s]{6,}["']"#
    )

    private static func containsCredential(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return sensitiveContent.firstMatch(in: text, range: range) != nil
    }

    // Resolve each component relative to a pinned directory descriptor so a moved symlink cannot escape the selected tree.
    private static func readRegularFile(_ relative: String, below root: URL, maxBytes: Int) -> Data? {
        let parts = relative.split(separator: "/").map(String.init)
        guard let name = parts.last, !parts.contains("..") else { return nil }
        var directory = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        for part in parts.dropLast() {
            let child = openat(directory, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0 else { return nil }
            close(directory)
            directory = child
        }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= maxBytes else { return nil }
        guard let bytes = try? handle.read(upToCount: Int(info.st_size)), bytes.count == info.st_size else { return nil }
        return bytes
    }
}

private actor CodeCatalog {
    static let shared = CodeCatalog()

    struct File: Sendable {
        var relative: String
        var priority: Int
        var projectMatch: Int
    }

    private struct Cached {
        var files: [String]
        var expires: Date
    }

    private var cache: [String: Cached] = [:]
    private let manager = FileManager.default
    private let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
    private let excludedDirs: Set<String> = [
        "node_modules", "vendor", "vendors", "build", "dist", "target", "out", "coverage", "deriveddata",
        "pods", "carthage", "packages-cache", "venv", "env", "__pycache__", "third_party", "third-party",
        "bower_components", "fixtures", "snapshots", "credentials", "secrets", "certificates", "keychains",
        "private_keys", "private-keys", "site-packages"
    ]
    private let extensions: Set<String> = [
        "swift", "m", "mm", "h", "hpp", "c", "cc", "cpp", "rs", "go", "py", "pyi", "js", "jsx",
        "ts", "tsx", "vue", "svelte", "rb", "java", "kt", "kts", "cs", "fs", "scala", "clj", "ex", "exs",
        "erl", "hs", "lua", "sh", "bash", "zsh", "sql", "proto", "graphql", "md", "mdx", "rst", "txt",
        "html", "css", "scss", "dart", "php", "r", "jl", "zig"
    ]

    func files(root: URL, question: String, history: String, noteHints: String) throws -> [File] {
        guard (try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map({
            $0.isDirectory == true && $0.isSymbolicLink != true
        }) == true, let entries = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
        else { throw RetrievalError.codeRootUnavailable(root) }
        cache = cache.filter { $0.value.expires > Date() }
        let top = classify(entries)
        var result = top.files.map { File(relative: $0.lastPathComponent, priority: 4, projectMatch: 0) }

        func normalized(_ text: String) -> String {
            " " + text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: " ") + " "
        }
        let questionText = normalized(question)
        let historyText = normalized(String(history.suffix(1_200)))
        let hints = normalized(noteHints)
        let projects = top.directories.map { url -> (URL, Int) in
            let name = normalized(url.lastPathComponent)
            if questionText.contains(name) { return (url, 18) }
            if historyText.contains(name) { return (url, 10) }
            if hints.contains(name) { return (url, 4) }
            return (url, 0)
        }
        let strongest = projects.map(\.1).max() ?? 0
        let selected = projects.filter { strongest < 10 || $0.1 == strongest }
        let isCollection = top.directories.count > 12 && !manager.fileExists(atPath: root.appendingPathComponent(".git").path)
        let budget = strongest >= 10 ? 10_000 : max(150, min(2_500, 28_000 / max(1, selected.count)))
        for (folder, weight) in selected {
            try Task.checkCancellation()
            if isCollection && weight == 0 && isLinkedCheckout(folder, root: root) { continue }
            let key = folder.path + "/#\(budget)"
            let relativePaths: [String]
            if let cached = cache[key] {
                relativePaths = cached.files
            } else {
                relativePaths = try collect(in: folder, limit: budget)
                cache[key] = Cached(files: relativePaths, expires: Date().addingTimeInterval(60))
            }
            result += relativePaths.map { path in
                let file = (path as NSString).lastPathComponent.lowercased()
                let depth = path.split(separator: "/").count
                let priority = (file.hasPrefix("readme.") ? 12 : 0) + max(0, 4 - depth)
                return File(relative: folder.lastPathComponent + "/" + path, priority: priority + weight, projectMatch: weight)
            }
        }
        return result
    }

    private func isLinkedCheckout(_ folder: URL, root: URL) -> Bool {
        let marker = folder.appendingPathComponent(".git")
        guard let info = try? marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 4_096,
              let line = try? String(contentsOf: marker, encoding: .utf8), line.hasPrefix("gitdir: ") else { return false }
        let path = String(line.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
        let gitDir = URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL.path
        guard let markerRange = gitDir.range(of: "/.git/worktrees/") else { return false }
        let primary = String(gitDir[..<markerRange.lowerBound])
        return primary.hasPrefix(root.standardizedFileURL.path + "/") && manager.fileExists(atPath: primary)
    }

    private func collect(in folder: URL, limit: Int) throws -> [String] {
        var queue = [folder]
        var cursor = 0
        var paths = [String]()
        let prefixCount = folder.path.count + 1
        while cursor < queue.count && paths.count < limit && cursor < limit + 100 {
            try Task.checkCancellation()
            let listing = children(of: queue[cursor])
            cursor += 1
            paths.append(contentsOf: listing.files.prefix(limit - paths.count).map { String($0.path.dropFirst(prefixCount)) })
            queue += listing.directories
        }
        return paths
    }

    private func children(of folder: URL) -> (directories: [URL], files: [URL]) {
        let urls = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        return classify(urls)
    }

    private func classify(_ urls: [URL]) -> (directories: [URL], files: [URL]) {
        var directories = [URL]()
        var files = [URL]()
        for url in urls {
            let name = url.lastPathComponent.lowercased()
            guard !name.hasPrefix("."), !excludedDirs.contains(name),
                  let flags = try? url.resourceValues(forKeys: Set(keys)), flags.isSymbolicLink != true else { continue }
            if flags.isDirectory == true {
                if !["app", "bundle", "framework", "xcodeproj", "xcworkspace", "xcassets"].contains(url.pathExtension.lowercased()) {
                    directories.append(url)
                }
            } else if flags.isRegularFile == true && extensions.contains(url.pathExtension.lowercased()) {
                let sensitive = ["credential", "password", "passwd", "secret", "token", "private_key", "private-key",
                                 "apikey", "api_key", "api-key", "id_rsa", "id_ed25519", ".min.", ".generated.", "-lock."]
                if !sensitive.contains(where: name.contains) { files.append(url) }
            }
        }
        return (directories.sorted { $0.path < $1.path }, files.sorted { $0.path < $1.path })
    }
}
