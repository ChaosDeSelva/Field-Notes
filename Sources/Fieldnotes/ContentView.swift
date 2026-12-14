import SwiftUI
import UniformTypeIdentifiers

enum Ink {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let canvas = adaptive(0xFAF9F5, 0x232724)
    static let sidebar = adaptive(0xF1F1EA, 0x1C201E)
    static let surface = adaptive(0xFFFEFC, 0x2A302C)
    static let tint = adaptive(0x315F4B, 0xA1CEAD)
    static let wash = adaptive(0xE5ECDF, 0x344437)
    static let muted = adaptive(0x59655C, 0xAAB4A9)
    static let rule = adaptive(0xD9DDD2, 0x424B44)
    static let mark = Color(red: 0.17, green: 0.32, blue: 0.25)
}

struct ContentView: View {
    @EnvironmentObject var space: Workspace
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 204)
            Rectangle().fill(Ink.rule).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                if let notice = space.notice {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                        Text(notice).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        if notice.localizedCaseInsensitiveContains("Claude") {
                            Button("Connection") { space.showSettings = true }
                        }
                        Button { space.notice = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss message")
                    }
                    .font(.callout).padding(14).background(Ink.wash)
                }
                switch space.section {
                case .library:
                    if let id = space.selected, let note = space.notes.first(where: { $0.id == id }) {
                        SourceView(note: note, backTitle: "Library").id(id)
                    } else { LibraryView(targeted: targeted) }
                case .wiki:
                    if let id = space.selected, let note = space.notes.first(where: { $0.id == id }) {
                        SourceView(note: note, backTitle: "Wiki").id(id)
                    } else { WikiView() }
                case .chat: ChatView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Ink.canvas).tint(Ink.tint)
        .overlay { if targeted { RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.tint, lineWidth: 3).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL, .plainText], isTargeted: $targeted, perform: receive)
        .sheet(isPresented: $space.showPaste) { PasteSheet() }
        .sheet(isPresented: $space.showSettings) { SettingsSheet() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "books.vertical.fill").font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white).frame(width: 34, height: 36)
                    .background(Ink.mark, in: RoundedRectangle(cornerRadius: 8))
                Text("Fieldnotes").font(.system(size: 24, weight: .medium, design: .serif))
            }.padding(.bottom, 32).padding(.leading, 6)
            nav("Library", "tray.full", .library)
            nav("Wiki", "book.pages", .wiki)
            nav("Chat", "bubble.left.and.bubble.right", .chat)
            Spacer()
            if space.workingNote != nil {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(space.importStatus).font(.caption) }
                    .padding(.horizontal, 9).padding(.bottom, 16)
            }
            Divider().padding(.bottom, 10)
            Button { space.showSettings = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "folder")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Code folder").font(.caption).foregroundStyle(Ink.muted)
                        Text(space.includeCode ? (space.codePath as NSString).lastPathComponent : "Disabled")
                            .font(.callout.weight(.medium)).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "slider.horizontal.3").font(.caption)
                }.padding(8).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Configure code context and Claude")
        }
        .padding(.horizontal, 14).padding(.top, 24).padding(.bottom, 14)
        .background(Ink.sidebar)
    }

    private func nav(_ title: String, _ icon: String, _ id: SectionID) -> some View {
        Button {
            space.section = id
            space.selected = nil
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 19)
                Text(title).font(.system(size: 14, weight: space.section == id ? .semibold : .regular))
                Spacer()
                if id == .library && !space.notes.isEmpty { Text("\(space.notes.count)").font(.caption.monospacedDigit()) }
            }.padding(.horizontal, 11).frame(height: 38)
            .foregroundStyle(space.section == id ? Ink.tint : .primary)
            .background(space.section == id ? Ink.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.bottom, 3)
    }

    private func receive(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, error in
                    Task { @MainActor in
                        if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                            space.importFiles([url])
                        } else { space.notice = error?.localizedDescription ?? "Couldn’t read this file. Use Import files to choose it in Finder." }
                    }
                }
            } else if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { object, error in
                    Task { @MainActor in
                        do {
                            if let error { throw error }
                            try space.add(title: "", text: object as? String ?? "")
                        } catch { space.notice = error.localizedDescription }
                    }
                }
            }
        }
        return !providers.isEmpty
    }
}

struct PageTitle: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 38, weight: .medium, design: .serif)) }
}

struct PaperMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Ink.wash)
                .overlay { RoundedRectangle(cornerRadius: 4).stroke(Ink.tint.opacity(0.5)) }
                .frame(width: 40, height: 50).rotationEffect(.degrees(-15)).offset(x: -7, y: 0)
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 1).fill(Ink.tint).frame(width: 13, height: 3)
                ForEach([23, 20, 15], id: \.self) { width in
                    Capsule().fill(Ink.tint.opacity(0.5)).frame(width: CGFloat(width), height: 2)
                }
            }.frame(width: 40, height: 50).background(Ink.surface, in: RoundedRectangle(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).stroke(Ink.tint) }
                .rotationEffect(.degrees(8)).offset(x: 5)
        }.frame(width: 68, height: 62).accessibilityHidden(true)
    }
}
