import SwiftUI

struct AgentPanel: View {
    @ObservedObject var state: ViewState
    @FocusState private var searching: Bool

    private var summary: String {
        if state.snapshot.time == nil { return "Checking" }
        if state.snapshot.waiting > 0 && state.snapshot.working == 0 { return "\(state.snapshot.waiting) waiting" }
        if state.snapshot.working == 0 {
            return state.snapshot.items.contains { $0.activity == .quiet } ? "Quiet" : "Idle"
        }
        return "\(state.snapshot.working + state.snapshot.waiting) active"
    }
    private var summaryInk: Color {
        if state.snapshot.working > 0 { return Ink.mint }
        if state.snapshot.waiting > 0 { return Ink.amber }
        return Ink.soft
    }
    private var header: some View {
        HStack(spacing: 3) {
            HStack(spacing: 8) {
                Wave().stroke(Ink.mint, style: StrokeStyle(lineWidth: 2.15, lineCap: .round, lineJoin: .round))
                    .frame(width: 21, height: 18)
                Text("Agent Lights").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text)
                Text(summary).font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(summaryInk).padding(.horizontal, 7).frame(height: 19)
                    .background(summaryInk.opacity(0.095), in: Capsule())
                Spacer(minLength: 0)
            }.frame(maxHeight: .infinity).overlay { Handle() }
            PanelButton(
                symbol: state.pinned ? "pin.fill" : "pin", title: state.pinned ? "Stop floating" : "Keep on top",
                selected: state.pinned
            ) { state.perform(.pin) }
            PanelButton(
                symbol: state.mini ? "chevron.down" : "chevron.up",
                title: state.mini ? "Show tasks" : "Compact view", size: 11
            ) { state.perform(.mini) }
            PanelButton(symbol: "xmark", title: "Hide in menu bar", size: 11) { state.perform(.hide) }
        }.frame(height: 43).padding(.leading, 15).padding(.trailing, 9)
    }

    @ViewBuilder
    private func tab(_ provider: Provider?, projects: Bool = false) -> some View {
        let selected = projects ? state.projects : (!state.projects && state.provider == provider)
        let count = state.snapshot.items.filter { $0.provider == provider && $0.activity.live }.count
        let missing = provider.flatMap { state.snapshot.notes[$0] }
        let waiting = state.snapshot.items.contains { $0.provider == provider && $0.activity == .waiting }
        Button {
            if projects != state.projects { state.perform(.projects) }
            state.provider = provider
            state.expanded = nil
        } label: {
            HStack(spacing: 3) {
                Text(projects ? "Projects" : provider?.rawValue ?? "All")
                if count > 0 {
                    Text(String(count)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(waiting ? Ink.amber : Ink.mint)
                } else if missing != nil {
                    Image(systemName: "info.circle").font(.system(size: 9))
                }
            }.font(.system(size: 11, weight: selected ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(selected ? Ink.text : Ink.soft)
                .minimumScaleFactor(0.85).frame(
                    maxWidth: provider == nil && !projects ? 34 : .infinity, minHeight: 24
                )
                .background(selected ? Color.white.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(
                projects
                    ? "Group chat by task"
                    : missing ?? (provider == nil ? "All providers" : "\(count) working or waiting"))
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            tab(nil)
            ForEach(Provider.allCases, id: \.self) { tab($0) }
            tab(nil, projects: true)
        }.padding(3).background(Color.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 11).padding(.bottom, 8)
    }

    private var compact: some View {
        HStack(spacing: 5) {
            ForEach(Provider.allCases, id: \.self) { p in
                let rows = state.snapshot.items.filter { $0.provider == p }
                let active = rows.filter { $0.activity.live }.count
                let light = rows.first?.activity ?? .idle
                Button {
                    state.clear()
                    state.projects = false
                    state.provider = p
                    state.perform(.mini)
                } label: {
                    HStack(spacing: 5) {
                        if rows.isEmpty {
                            Image(systemName: "questionmark.circle").foregroundStyle(Ink.muted)
                        } else {
                            Light(activity: light).id(light)
                        }
                        Text(p.rawValue).foregroundStyle(Ink.text)
                        if active > 0 { Text(String(active)).foregroundStyle(light.color) }
                    }.font(.system(size: 11.5, weight: .medium)).frame(maxWidth: .infinity, minHeight: 30)
                        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(state.snapshot.notes[p] ?? "Show \(p.rawValue) tasks")
            }
        }.padding(.horizontal, 11).padding(.bottom, 11)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: state.query.isEmpty ? "moon.zzz" : "magnifyingglass").font(.system(size: 21))
            Text(
                state.snapshot.time == nil
                    ? "Checking agents…"
                    : !state.query.isEmpty
                        ? "No matching agents"
                        : state.provider.flatMap { state.snapshot.notes[$0] }
                            ?? (state.activeOnly ? "No active agents" : "No local sessions found")
            )
            .font(.system(size: 13, weight: .medium))
            if state.activeOnly && state.provider == .gemini && state.query.isEmpty
                && !state.snapshot.cliIDs.isEmpty
            {
                Button("Show recent Gemini sessions") {
                    state.activeOnly = false
                    state.expanded = nil
                }.buttonStyle(.plain).foregroundStyle(Ink.mint)
            } else if state.provider != nil || !state.query.isEmpty || state.activeOnly {
                Button("Show all") { state.clear() }.buttonStyle(.plain).foregroundStyle(Ink.mint)
            }
        }.foregroundStyle(Ink.soft).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        let rows = state.rows
        return ZStack {
            if rows.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            if let source = state.provider, let note = state.snapshot.notes[source] {
                                Text(note).font(.caption).foregroundStyle(Ink.amber).padding(.vertical, 6)
                            }
                            ForEach(rows, id: \.key) { agent in
                                SessionRow(
                                    agent: agent, open: state.expanded == agent.key, privacy: state.privacy,
                                    cli: state.snapshot.cliIDs.contains(agent.id) && agent.provider == .gemini,
                                    perform: state.perform
                                ) {
                                    let opening = state.expanded != agent.key
                                    state.expanded = opening ? agent.key : nil
                                    if opening {
                                        DispatchQueue.main.async {
                                            withAnimation(.easeOut(duration: 0.16)) { proxy.scrollTo(agent.key) }
                                        }
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity)
                    }.onChange(of: state.query) { _, _ in
                        if let first = rows.first { proxy.scrollTo(first.key, anchor: .top) }
                    }.id((state.provider?.rawValue ?? "") + String(state.activeOnly))
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reviewGoal(_ plan: ContinuationPlan) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Keep working in Gemini?", systemImage: "sparkles")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: state.privacy ? "Task hidden" : plan.agent.task)
                    .lineLimit(1).font(.system(size: 12, weight: .medium))
                Text(verbatim: state.privacy ? "Original workspace" : plan.directory.path)
                    .font(.system(size: 11)).truncationMode(.middle).lineLimit(1).foregroundStyle(Ink.muted)
            }.foregroundStyle(Ink.soft)
            Text(verbatim: "/goal " + ContinuationPlan.instruction)
                .font(.system(size: 12)).lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(Ink.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            Text("Uses Gemini quota. Starts a local server if needed. Work can continue after Terminal closes.")
                .font(.system(size: 11.5)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button {
                    state.dismiss()
                } label: {
                    Text("Cancel").frame(maxWidth: .infinity, minHeight: 30)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                Button {
                    state.perform(.start(plan))
                } label: {
                    Text("Start goal").frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(Ink.bg).background(Ink.mint, in: RoundedRectangle(cornerRadius: 8))
                }
            }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold))
        }.padding(.horizontal, 15).padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.bg)
    }

    private func issueView(_ problem: ResumeIssue) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.amber).font(.system(size: 24))
            Text(problem.message).font(.system(size: 13)).multilineTextAlignment(.center)
            Button("Back to sessions") { state.dismiss() }.buttonStyle(.plain).foregroundStyle(Ink.mint)
        }.padding(.horizontal, 22).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.bg)
    }

    private var footer: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(
                Ink.muted)
            TextField(
                "", text: $state.query,
                prompt: Text(state.privacy ? "Find an agent" : "Find agent or task").foregroundColor(Ink.muted)
            )
            .font(.system(size: 12)).textFieldStyle(.plain).focused($searching).accessibilityLabel("Find an agent")
            .onChange(of: state.focusSearch) { _, _ in searching = true }
            if !state.query.isEmpty {
                PanelButton(symbol: "xmark.circle.fill", title: "Clear search", size: 11) { state.query = "" }
            }
            Button {
                state.activeOnly.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(
                        systemName: state.activeOnly
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
                    )
                    .font(.system(size: 12.5))
                    Text("Active").font(.system(size: 11.5, weight: .medium))
                }.foregroundStyle(state.activeOnly ? Ink.mint : Ink.soft)
                    .padding(.horizontal, 5).frame(height: 24)
                    .background(
                        state.activeOnly ? Ink.mint.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7)
                    )
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(
                state.activeOnly ? "Include idle agents" : "Working, waiting or quiet sessions")
            Rectangle().fill(Ink.line).frame(width: 1, height: 14)
            PanelButton(symbol: "ellipsis", title: "Options and quit", size: 15) { state.perform(.menu) }
        }.padding(.leading, 15).padding(.trailing, 9).frame(height: 36)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if state.mini {
                compact
            } else if let issue = state.issue {
                issueView(issue)
            } else if let plan = state.review {
                reviewGoal(plan)
            } else {
                tabs
                Rectangle().fill(Ink.line).frame(height: 0.5)
                if state.projects {
                    ProjectChat(state: state)
                } else {
                    list.background(Ink.bg)
                    Rectangle().fill(Ink.line).frame(height: 0.5)
                    footer
                }
            }
        }.frame(width: ViewState.width, height: state.height)
            .background(Ink.head).foregroundStyle(Ink.text)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(
                    Color.white.opacity(0.14), lineWidth: 1
                ).allowsHitTesting(false)
            }
            .environment(\.colorScheme, .dark)
    }
}
