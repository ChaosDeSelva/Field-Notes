import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var space: Workspace
    @FocusState private var composing: Bool
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PageTitle(text: "Chat")
                Spacer()
                Toggle("Include code", isOn: $space.includeCode).toggleStyle(.switch).controlSize(.small)
                    .help(space.codePath)
                if !space.chat.isEmpty {
                    Menu { Button("Clear conversation…", role: .destructive) { confirmClear = true } }
                        label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Chat actions")
                        .disabled(!space.chatStatus.isEmpty)
                }
            }.padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 18)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if space.chat.isEmpty { welcome.padding(.top, 28) }
                        ForEach(space.chat) { entry in
                            ChatBubble(entry: entry)
                        }
                        if !space.chatStatus.isEmpty {
                            HStack { ProgressView().controlSize(.small); Text(space.chatStatus) }
                                .font(.callout).foregroundStyle(Ink.muted)
                        } else if space.chat.last?.role == "user" {
                            Button("Retry answer") { space.ask(retry: true) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(.horizontal, 32).padding(.vertical, 20)
                }
                .onChange(of: space.chat.count) { _, _ in scroll.scrollTo("end", anchor: .bottom) }
                .onChange(of: space.chatStatus) { _, _ in scroll.scrollTo("end", anchor: .bottom) }
                .onAppear { if !space.chat.isEmpty { scroll.scrollTo("end", anchor: .bottom) } }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 12) {
                    TextField("Ask about your notes or code…", text: $space.draft, axis: .vertical)
                        .lineLimit(1...5).textFieldStyle(.plain).font(.body)
                        .padding(.vertical, 6).focused($composing)
                        .onSubmit { space.ask() }
                    if space.chatStatus.isEmpty {
                        Button { space.ask() } label: { Image(systemName: "arrow.up").frame(width: 22, height: 22) }
                            .buttonStyle(.borderedProminent).tint(Ink.mark)
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(space.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityLabel("Send question").help("Send (⌘Return)")
                    } else {
                        Button { space.stopAnswer() } label: { Image(systemName: "stop.fill").frame(width: 22, height: 22) }
                            .buttonStyle(.bordered).accessibilityLabel("Stop response")
                    }
                }.padding(11).background(Ink.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Ink.rule) }
                HStack(spacing: 6) {
                    Image(systemName: space.includeCode ? "folder" : "tray.full")
                    Text(space.includeCode ? "Claude receives your question, recent chat history, and matching excerpts from your notes and \((space.codePath as NSString).abbreviatingWithTildeInPath)." : "Claude receives your question, recent chat history, and matching note excerpts.")
                }.font(.caption).foregroundStyle(Ink.muted)
            }.padding(.horizontal, 24).padding(.bottom, 18).padding(.top, 6)
        }
        .alert("Clear this conversation?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear chat", role: .destructive) { space.clearChat() }
        } message: { Text("This removes the saved questions, answers and their cited excerpts from chat.") }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "text.bubble").font(.system(size: 30, weight: .light)).foregroundStyle(Ink.tint)
            Text("Ask your library").font(.system(size: 26, weight: .medium, design: .serif))
            Text("Ask about a decision, compare two transcripts, or name a project to find the code behind a note. Each answer includes the excerpts Claude received.")
                .foregroundStyle(Ink.muted).lineSpacing(3).frame(maxWidth: 470, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatBubble: View {
    let entry: ChatEntry
    @State private var expanded = false

    private var displayText: AttributedString {
        guard entry.role == "assistant",
              var rich = try? AttributedString(markdown: entry.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else { return AttributedString(entry.text) }
        rich.link = nil
        return rich
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(entry.role == "user" ? "You" : "Claude").font(.callout.weight(.semibold)).foregroundStyle(Ink.tint)
            Text(displayText).textSelection(.enabled).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if !entry.evidence.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(entry.evidence.enumerated()), id: \.offset) { index, item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("[\(index + 1)]  \(item.label)").font(.caption.weight(.semibold)).textSelection(.enabled)
                                Text(item.text).font(.caption).foregroundStyle(Ink.muted).textSelection(.enabled)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.top, 7)
                } label: {
                    Text("\(entry.evidence.count) source \(entry.evidence.count == 1 ? "excerpt" : "excerpts")")
                        .font(.caption.weight(.semibold)).foregroundStyle(Ink.tint)
                }.padding(.top, 6)
            }
        }.padding(16)
        .background(entry.role == "user" ? Ink.wash.opacity(0.6) : Ink.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).stroke(Ink.rule.opacity(0.8)) }
        .padding(.leading, entry.role == "user" ? 35 : 0)
        .padding(.trailing, entry.role == "user" ? 0 : 12)
    }
}

struct SettingsSheet: View {
    @EnvironmentObject private var space: Workspace
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(text: "Settings")
            Divider()
            Label("Claude subscription", systemImage: "person.crop.circle").font(.headline)
            Text("Fieldnotes uses the Claude Code sign-in on this Mac to generate facts and answer questions.")
                .foregroundStyle(Ink.muted)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button(space.checkingSubscription ? "Checking…" : "Check connection") { space.checkSubscription() }
                    .disabled(space.checkingSubscription)
                Text(space.subscription).font(.callout).textSelection(.enabled)
            }
            Divider()
            HStack { Label("Code folder", systemImage: "folder").font(.headline); Spacer(); Toggle("Include in chat", isOn: $space.includeCode).toggleStyle(.switch).controlSize(.small) }
            Text("Chat searches for relevant passages in this folder and includes matching excerpts with your question.")
                .foregroundStyle(Ink.muted)
            HStack {
                Text((space.codePath as NSString).abbreviatingWithTildeInPath).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Button("Choose folder…") { space.chooseCodeFolder() }
            }
            Divider()
            HStack {
                Button { space.showWiki() } label: { Label("Show local wiki", systemImage: "book.pages") }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 500).background(Ink.canvas)
            .onAppear { space.checkSubscription() }
    }
}
