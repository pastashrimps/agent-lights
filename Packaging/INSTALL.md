# Agent Lights for macOS

This build needs Apple silicon and macOS 14 or later. Keep the extracted folder in a permanent location. Inside the plugin folder, open **Agent Lights.app**. The waveform in the menu bar brings the panel back. Use **… → Quit Agent Lights** to exit.

The build is ad hoc signed and has no Apple notarization. macOS may block downloaded builds. If that happens, build from the corresponding source tag with **make check** on a Mac with Xcode and Python 3. The resulting ZIP is in the .build directory.

Choose **Projects** to see recorded local chats grouped by task. Hover over an agent to identify its harness and model. Click to filter the conversation. Antigravity provides summaries only. The eye button hides text.

## Optional ChatGPT and Codex plugin

From the extracted folder containing this file, run these commands with the Codex CLI.

~~~sh
codex plugin marketplace add "$PWD"
codex plugin add agent-lights@agent-lights-local
~~~

In a new chat, ask “Open Agent Lights.” Restart the desktop app if the new skill is missing.

To uninstall, quit the app and run the following commands.

~~~sh
codex plugin remove agent-lights@agent-lights-local
codex plugin marketplace remove agent-lights-local
~~~

## Privacy and connections

The panel reads local agent records. Task labels may contain private content. **Hide Task Text** still shows agent and workspace names. Opening the panel keeps the labels on this Mac. Asking for a task summary in chat includes active task labels in that chat.

**Resume** opens an existing Antigravity CLI session in Terminal. **Keep working** previews a goal. Choosing **Start goal** sends it through the installed CLI, can consume quota and can keep work running after you close Terminal. To stop an active goal, open **… → Open Gemini Agent View**, select the task and press **s**.
