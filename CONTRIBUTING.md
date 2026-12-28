# Working on Agent Lights

Use an Apple silicon Mac with Xcode, Python 3.9 or later and Make. Open `Package.swift` in Xcode or work from the repository root. All dependencies ship with macOS and Xcode.

| Command | What it does |
| --- | --- |
| `swift run AgentLights` | Open the local monitor. Quit an existing copy first. |
| `swift test` | Run isolated XCTest fixtures for readers, filtering, display masking and Gemini actions. |
| `make format` | Apply the repository Swift format settings. |
| `make screenshots` | Render sample panels and check that switching between short and long chats paints text without scrolling on a logged-in Mac. Inspect all five PNGs before staging. |
| `make check` | Test, build, verify the signature and audit the Git index and ZIP. |

## Where to change behavior

Inside `Sources/AgentLights`, start at the boundary closest to the change.

- **Core** holds activity states, filtering, display masking and the JSON summaries. Keep this layer independent of the window and filesystem.
- **Readers** translates local formats into feeds. Each reader takes a home directory and a clock value. Use a synthetic store in a temporary directory to reproduce a format change. Centralize SQLite access policy in `ReadOnlyStore`.
- **UI** renders a snapshot and emits panel actions. The screenshot target links only Core, UI and the two capture helpers.
- **Mac** owns the app lifecycle, polling queue and Terminal launches. Continuation tests use a stub CLI. Verify both the positive path and the refusal path when changing launch rules.

Run the relevant test first, for example `swift test --filter GeminiReaderTests`. A fixture should describe the reported behavior without relying on installed agents.

## Release a version

1. Set the version in `Packaging/plugin/plugin.json` and increment the build number in `Packaging/Info.plist`. Packaging derives the app version and compatibility manifest.
2. Stage intended changes. Run `git diff --cached --check` and `make check`. Review the actual diff and images. The offline audit checks staged blobs and archive contents for common leaks. It cannot tell which ordinary prose is confidential.
3. Extract the ZIP into an empty folder. Check the signature with `codesign --verify --strict "Agent Lights/plugin/Agent Lights.app"`. Test the plugin in an isolated Codex home. Verify the checksum from `.build`.
4. Push the reviewed commit to main and wait for Check. Tag that commit with an annotated version tag. Upload only the matching ZIP and SHA256SUMS to a draft release. Download both, verify the checksum, then publish. Keep the signing and hardware requirements in the release notes.
