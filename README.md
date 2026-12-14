# Fieldnotes

Fieldnotes is a native Mac app that turns notes and transcripts into a local Markdown wiki. Each factual bullet comes with a passage you can check against the original text. Ask a question in Chat to bring those sources together with relevant code from a folder on your Mac.

## Run Fieldnotes

Use macOS 14 or later and install Xcode or the Apple Command Line Tools with Swift 6 and Swift Testing. For analysis and chat, install the current Claude Code CLI and use a Claude subscription that includes Claude Code. [Claude Code installation guide](https://code.claude.com/docs/en/setup#install-claude-code)

Sign in through Claude Code in Terminal. Fieldnotes runs your local CLI for each request, using your plan’s usage allowance. [Anthropic’s explanation of CLI usage and billing](https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans)

```sh
claude auth login --claudeai
```

Clone the repository, build the app, and open it.

```sh
git clone https://github.com/ChaosDeSelva/Field-Notes.git
cd Field-Notes
./Packaging/build-app.sh
open .build/Fieldnotes.app
```

In Fieldnotes, open **Settings** (⌘,) and choose **Check connection**. To run the test suite locally, use `./Packaging/test.sh`. The tests use fixtures and run without a Claude account.

## Add a source and ask a question

1. Drop a file into **Library**, choose **Import files** (⌘O), or use **Paste text** (⌘N). Import starts analysis automatically. Fieldnotes accepts plain text, Markdown, SRT, VTT, RTF, DOCX, and PDFs with selectable text. Files and their extracted text can each be up to 16 MiB. Transcribe audio or run OCR on scans before importing.
2. Open a source to read its summary, facts, and supporting quotes. Fieldnotes checks that each quote occurs in the imported text. **Wiki** groups pages by topic. **Show in Finder** reveals the Markdown index.
3. In **Chat**, ask a question such as “Which rollout decision did we make, and where does the code implement it?” Expand the source excerpts below the reply to inspect its evidence. Retrieval uses a bounded search, so naming the project, file, or feature helps narrow the results.

## Local storage and Claude requests

Fieldnotes keeps the library in `~/Library/Application Support/Fieldnotes/`. `Sources/` holds plain-text copies of imports. `Wiki/index.md` links to the generated source pages. Back up the whole folder to preserve the notes, wiki, and chat together.

- **Analysis** sends the source title, its text, and existing topic names to Claude. Longer sources are sent in chunks.
- **Chat** sends your question, recent conversation history, and selected excerpts from notes and code. This can include source titles, relative file paths, and lines of code. Fieldnotes reads project files locally and runs Claude Code with its tools disabled.
- **Code folder** search is opt-in. In **Settings**, turn on **Include in chat** to search the suggested `~/Code` folder, or use **Choose folder…** to enable search for one project. Turning it off excludes the folder from future searches. Earlier answers retain their cited excerpts until you clear the chat.

## License

Fieldnotes is available under the [MIT License](LICENSE).
