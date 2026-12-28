# Agent Lights

See which local agents are working, waiting for you, or idle in a floating Mac window. Switch between **Codex**, **Gemini** and **Hermes**, or collapse the window to three lights.

<img src="Docs/Images/overview.png" width="336" alt="Four example sessions with working, waiting and idle indicators"> <img src="Docs/Images/compact.png" width="336" alt="The 336 by 84 point compact view with one light per provider">

## Get started

Requires an Apple silicon Mac running macOS 14 or later. Download the macOS ZIP and SHA256SUMS from **Releases**. From the download folder, run `shasum -a 256 -c SHA256SUMS`. Extract the ZIP and open **plugin → Agent Lights.app**.

The app is ad hoc signed and has no Apple notarization. If macOS blocks the downloaded app, [build it locally](CONTRIBUTING.md). To open the window from ChatGPT or Codex, [install the optional plugin](Packaging/INSTALL.md).

- Click any row for the full task label and time. Search by agent name or task.
- Use **Active** to hide idle history. Select **⌃** for the compact view. Click a provider to expand it.
- Drag the title to move the panel. The pin keeps it on top. **×** hides it in the menu bar.

## Projects

Choose **Projects** in the small window. The three quick picks and the drop-down switch between tasks. Hover over a member to see the harness, model when available, and task. Select a member to filter the chat or choose **All**. **Tools** adds call names and result status. The down arrow follows new events. **Earlier** loads 40 more records per member.

<img src="Docs/Images/projects.png" width="336" alt="Projects tab with a fictional group conversation">

The timeline combines saved prompts, replies, assignments and explicit messages in time order. Agents may work independently. A tool request alone doesn't prove delivery. Sessions are grouped by recorded parent links. A Hermes one-shot can also join a party when a single launching session ran an explicit one-shot command in its folder within the startup window. Its hover label marks that link as inferred.

Hermes, Codex and Gemini CLI expose different records. Antigravity shows task summaries only. The chat reads the selected party while Projects is visible. It does not send messages, inspect private reasoning fields, or start agents. Chat text may contain sensitive data even after masking. Use the eye button to hide it before sharing your screen.

## Read the lights

| Light | Meaning |
| --- | --- |
| Pulsing green | The source reports a running turn. |
| Amber | A step is waiting, possibly for your input. |
| Blue | **Recent** means a file changed. **Quiet** means Antigravity still reports busy after 30 minutes without updates. |
| Gray | No current work reported. |
| Red | A task failed or its data is unavailable. |

The active count includes working and waiting sessions. Quiet sessions stay visible under **Active** so you can investigate them without launching duplicates.

## Continue a Gemini task

Expand an idle Antigravity CLI session. **Resume** opens the saved conversation in its original folder without a new prompt. **Keep working** shows the proposed goal first. **Start goal** sends it through the installed CLI and can consume quota.

<img src="Docs/Images/resume.png" width="336" alt="Expanded Antigravity CLI session showing the two available actions"> <img src="Docs/Images/goal.png" width="336" alt="Goal preview with explicit Cancel and Start goal buttons">

The goal can keep running on the local shared server after Terminal closes. Use **… → Open Gemini Agent View** to inspect it. Select a task there and press **s** to stop it. A working or changed session, a missing workspace, or a child task can prevent a restart. See Google's [goal](https://antigravity.google/docs/commands/goal/) and [Agent View](https://antigravity.google/docs/cli/agent-view/) guides.

## Data and privacy

The monitor reads local records every three seconds while visible and every six seconds while hidden. It requires no API key. All screenshots above use fictional sessions.

| Source | Local coverage |
| --- | --- |
| Codex | ChatGPT and Codex threads and named subagents under `~/.codex`. A subagent can inherit a parent title. |
| Gemini | Antigravity desktop and CLI summaries and Gemini CLI chat files under `~/.gemini`. Antigravity may use other models. Only local Antigravity CLI sessions support resume. |
| Hermes | Default and named profiles under `~/.hermes`, including turn leases and delegated jobs. |

Browser-only and remote-only tasks without a local record are invisible. The list keeps detected live sessions, 20 recent inactive sessions per source and at least one entry per discovered Hermes profile. Local formats can change. A Codex turn with no updates for 15 minutes may appear idle.

**Hide Task Text** keeps names visible. Labels can include parts of prompts, and automatic masking cannot catch every secret. The panel keeps monitoring local. Asking the plugin for task details includes active labels in that chat. Explicit Gemini actions use your installed CLI and its normal account permissions.

## Development

Run `make check` from a clone with Xcode and Python 3. The [contributor guide](CONTRIBUTING.md) maps the code, tests, screenshots and release process.
