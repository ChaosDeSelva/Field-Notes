import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var space: Workspace
    let targeted: Bool
    @State private var filter = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                PageTitle(text: "Library")
                VStack(spacing: 12) {
                    PaperMark()
                    Text("Drop notes or transcripts").font(.system(size: 23, weight: .medium, design: .serif))
                    Text("Claude turns each source into a wiki page with quoted evidence.")
                        .font(.callout).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button { space.chooseFiles() } label: { Label("Import files", systemImage: "arrow.down.doc") }
                            .buttonStyle(.borderedProminent).tint(Ink.mark).controlSize(.large)
                        Button { space.showPaste = true } label: { Label("Paste text", systemImage: "doc.on.clipboard") }
                            .buttonStyle(.bordered).controlSize(.large)
                    }.padding(.top, 4)
                    Text("Plain text, Markdown, SRT, VTT, RTF, Word and text-based PDFs")
                        .font(.caption).foregroundStyle(Ink.muted)
                }
                .padding(20).frame(maxWidth: .infinity).padding(.vertical, space.notes.isEmpty ? 25 : 2)
                .background(targeted ? Ink.wash : Ink.wash.opacity(0.42), in: RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Ink.tint.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                HStack {
                    Text("Sources").font(.title3.weight(.semibold))
                    Spacer()
                    if !space.notes.isEmpty {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            TextField("Find a source", text: $filter).textFieldStyle(.plain)
                        }.font(.callout).padding(7).frame(width: 185)
                        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).stroke(Ink.rule) }
                    }
                }
                if space.notes.isEmpty {
                    Text("Imported sources will appear here. You can always return to the original text.")
                        .foregroundStyle(Ink.muted)
                } else {
                    let matches = space.notes.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) || $0.body.localizedCaseInsensitiveContains(filter) }
                    if matches.isEmpty { Text("No matching sources.").foregroundStyle(Ink.muted) }
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { note in
                            Button { space.selected = note.id } label: {
                                HStack(spacing: 13) {
                                    Image(systemName: "doc.text").foregroundStyle(Ink.tint)
                                        .frame(width: 36, height: 42).background(Ink.wash.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(note.title).font(.headline).lineLimit(1)
                                        Text(note.created.formatted(date: .abbreviated, time: .omitted))
                                            .font(.caption).foregroundStyle(Ink.muted)
                                    }
                                    Spacer()
                                    Text(note.analyzed ? "\(note.facts.count) facts" : (space.workingNote == note.id ? "Reading…" : "Awaiting analysis"))
                                        .font(.caption).foregroundStyle(Ink.muted)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
                                }.padding(.vertical, 12).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }.padding(32).frame(maxWidth: 970, alignment: .leading).frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

struct WikiView: View {
    @EnvironmentObject private var space: Workspace
    @State private var topic: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    PageTitle(text: "Wiki")
                    Spacer()
                    Button { space.showWiki() } label: { Label("Show in Finder", systemImage: "folder") }
                }
                Text("A local Markdown page for each analyzed source. Open a page to read its facts alongside the supporting passages.")
                    .foregroundStyle(Ink.muted)
                Divider()
                let pages = space.notes.filter(\.analyzed)
                if pages.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "book.pages").font(.title).foregroundStyle(Ink.tint)
                        Text("Your wiki starts with a source").font(.system(size: 24, design: .serif))
                        Text("Add a note or transcript in the library to generate your first page.").foregroundStyle(Ink.muted)
                        Button("Go to Library") { space.section = .library; space.selected = nil }
                    }.padding(.vertical)
                }
                let topics = Array(Set(pages.flatMap { $0.topics ?? [] })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                if !topics.isEmpty {
                    Picker("Topic", selection: $topic) {
                        Text("All topics").tag(String?.none)
                        ForEach(topics, id: \.self) { name in Text(name).tag(Optional(name)) }
                    }.fixedSize()
                }
                ForEach(pages.filter { note in topic.map { note.topics?.contains($0) == true } ?? true }) { note in
                    Button { space.selected = note.id } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(note.title).font(.system(size: 22, weight: .medium, design: .serif))
                            Text(note.summary).lineLimit(2).foregroundStyle(Ink.muted)
                            Text("\(note.facts.count) facts").font(.caption).foregroundStyle(Ink.tint)
                        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Ink.rule) }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(32).frame(maxWidth: 970, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}

struct SourceView: View {
    @EnvironmentObject private var space: Workspace
    let note: SourceNote
    let backTitle: String
    @State private var original = false
    @State private var confirmRemoval = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button { space.selected = nil } label: { Label(backTitle, systemImage: "chevron.left") }
                        .buttonStyle(.plain).foregroundStyle(Ink.tint)
                    Spacer()
                    Menu {
                        Button("Remove source…", role: .destructive) { confirmRemoval = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Source actions")
                }
                Text(note.title).font(.system(size: 34, weight: .medium, design: .serif))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 9) {
                    Text(note.created.formatted(date: .long, time: .omitted))
                    Text("·")
                    Text("\(note.body.split(whereSeparator: { $0.isWhitespace }).count.formatted()) words")
                }.font(.caption).foregroundStyle(Ink.muted)
                Picker("View", selection: $original) {
                    Text("Wiki page").tag(false)
                    Text("Original text").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Divider()
                if original {
                    Text(note.body).font(.body).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if note.analyzed {
                    Text(note.summary).font(.system(size: 17, design: .serif)).lineSpacing(5).textSelection(.enabled)
                    Text("Facts").font(.title3.weight(.semibold)).padding(.top, 6)
                    if note.facts.isEmpty { Text("Claude found no factual claims in this source.").foregroundStyle(Ink.muted) }
                    ForEach(Array(note.facts.enumerated()), id: \.offset) { _, fact in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(Ink.tint).frame(width: 5, height: 5)
                                Text(fact.text).font(.body.weight(.medium)).textSelection(.enabled)
                            }
                            HStack(spacing: 10) {
                                Rectangle().fill(Ink.rule).frame(width: 2)
                                Text(fact.quote).font(.callout).foregroundStyle(Ink.muted).textSelection(.enabled)
                            }.fixedSize(horizontal: false, vertical: true).padding(.leading, 15)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if space.workingNote == note.id {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(space.importStatus + "…").foregroundStyle(Ink.muted)
                        Button("Stop analysis") { space.pauseAnalysis() }
                    }
                } else {
                    Text("Your original is saved. Generate a wiki page to see facts and supporting quotes.")
                        .foregroundStyle(Ink.muted)
                    Button("Generate facts") { space.generate(note.id) }.buttonStyle(.borderedProminent).tint(Ink.mark)
                }
            }.padding(32).frame(maxWidth: 940, alignment: .leading).frame(maxWidth: .infinity)
        }
        .alert("Remove this source?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove source", role: .destructive) { space.removeSource(note.id) }
        } message: { Text("This removes the library copy and its wiki page. Earlier chat answers keep their cited excerpts.") }
    }
}

struct PasteSheet: View {
    @EnvironmentObject private var space: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var bodyText = ""
    @State private var errorText: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Paste a source").font(.system(size: 28, weight: .medium, design: .serif))
            TextField("Title (optional)", text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $bodyText).font(.body).scrollContentBackground(.hidden)
                .padding(7).frame(minHeight: 210).background(Ink.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(Ink.rule) }
                .accessibilityLabel("Note or transcript text")
            if let errorText { Text(errorText).foregroundStyle(.red) }
            HStack {
                Button("Paste from clipboard") { if let value = NSPasteboard.general.string(forType: .string) { bodyText = value } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add source") {
                    do { try space.add(title: title, text: bodyText); dismiss() }
                    catch { errorText = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
                    .disabled(bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 540).background(Ink.canvas)
    }
}
