import SwiftUI

struct ProjectChat: View {
    @ObservedObject var state: ViewState
    @State private var member: String?
    @State private var hovered: String?
    @State private var tools = false
    @State private var follow = true
    @State private var earlier = false
    private let colors = [
        Ink.mint, Ink.blue, Ink.amber, Color(hex: 0xC5A9FF), Color(hex: 0x73D7E6), Color(hex: 0xF9ABBE),
    ]
    private func tint(_ agent: Agent, _ party: Party) -> Color {
        colors[(party.members.firstIndex { $0.id == agent.id } ?? 0) % colors.count]
    }

    var body: some View {
        VStack(spacing: 0) {
            if state.privacy {
                Label("Task text hidden", systemImage: "eye.slash").foregroundStyle(Ink.soft).frame(
                    maxWidth: .infinity, maxHeight: .infinity)
            } else if let party = state.party {
                choices(party)
                members(party)
                Divider()
                messages(party)
                    .overlay(alignment: .top) {
                        if let a = party.members.first(where: { $0.id == hovered }) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: party.name(a) + " · " + a.activity.label).foregroundStyle(
                                    tint(a, party)
                                ).fontWeight(.semibold)
                                Text(verbatim: a.hover)
                                Text(verbatim: a.task).foregroundStyle(Ink.soft).lineLimit(3)
                            }.font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                                .padding(10).frame(width: 310, alignment: .leading)
                                .background(Ink.head, in: RoundedRectangle(cornerRadius: 10))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10).strokeBorder(Ink.soft.opacity(0.22))
                                }
                                .shadow(color: .black.opacity(0.45), radius: 6, y: 3).padding(.top, 2)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                Text("No local projects").foregroundStyle(Ink.muted).frame(
                    maxWidth: .infinity, maxHeight: .infinity)
            }
            footer
        }.foregroundStyle(Ink.text).background(Ink.bg)
            .onChange(of: state.selectedParty) { _, _ in
                member = nil
                hovered = nil
                follow = true
            }
            .onChange(of: state.privacy) { _, _ in
                member = nil
                hovered = nil
            }
    }

    private func choices(_ current: Party) -> some View {
        var recent = Array(state.parties.prefix(3))
        if !recent.contains(where: { $0.key == current.key }) { recent = [current] + recent.prefix(2) }
        return HStack(spacing: 3) {
            ForEach(recent, id: \.key) { p in
                let selected = p.key == current.key
                Button {
                    if !selected { state.choose(p) }
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(p.active ? Ink.mint : Ink.muted).frame(width: 5, height: 5)
                        Text(verbatim: p.title).lineLimit(1).truncationMode(.tail)
                    }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 5)
                        .frame(maxWidth: .infinity, minHeight: 23)
                        .background(
                            selected ? Color.white.opacity(0.115) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).help(p.title).foregroundStyle(selected ? Ink.text : Ink.soft)
            }
            Menu {
                ForEach(state.parties, id: \.key) { p in
                    Button {
                        state.choose(p)
                    } label: {
                        Text(
                            verbatim: "\(p.lead.provider.rawValue) · \(p.members.count) · "
                                + String(p.title.prefix(66)))
                    }
                }
            } label: {
                Image(systemName: "chevron.down.circle").foregroundStyle(Ink.soft).frame(width: 21, height: 23)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Choose a project")
        }.padding(.horizontal, 9).padding(.top, 6)
    }

    private func members(_ party: Party) -> some View {
        HStack(spacing: 6) {
            Button("All") { member = nil }.buttonStyle(.plain).foregroundStyle(member == nil ? Ink.mint : Ink.soft)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(party.members, id: \.key) { a in
                        let color = tint(a, party)
                        let label = party.name(a)
                        Button {
                            member = member == a.id ? nil : a.id
                        } label: {
                            Text(
                                verbatim: (String(label.prefix(1))
                                    + (label.last?.isNumber == true
                                        ? String(label.suffix(1)) : String(label.dropFirst().prefix(1))))
                                    .uppercased()
                            )
                            .font(.system(size: 10, weight: .semibold)).frame(width: 25, height: 23)
                            .foregroundStyle(color)
                            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7).strokeBorder(
                                    member == a.id ? color : Color.clear)
                            }
                            .overlay(alignment: .bottomTrailing) {
                                Circle().fill(a.activity.color).frame(width: 6, height: 6).offset(x: 1, y: 1)
                            }
                        }.buttonStyle(.plain).accessibilityLabel(label + " " + a.hover)
                            .onHover { inside in
                                if inside { hovered = a.id } else if hovered == a.id { hovered = nil }
                            }
                    }
                }.padding(.vertical, 2)
            }
            Text("\(party.members.count) " + (party.members.count == 1 ? "agent" : "agents")).foregroundStyle(
                Ink.muted)
        }.font(.system(size: 11)).padding(.horizontal, 12).frame(height: 35)
    }

    // Give each conversation and filter its own scroll position. The empty
    // loading state must not supply estimated row heights to the loaded chat.
    private struct TranscriptID: Hashable {
        let party: String
        let member: String?
        let tools: Bool
        let empty: Bool
    }

    private func messages(_ party: Party) -> some View {
        let lines = state.chat.lines.filter { e in
            (tools || !e.tool) && (member == nil || e.member == member || e.target == member)
        }
        return ScrollViewReader { proxy in
            ScrollView {
                // Measure the loaded page before scrolling. With variable-height
                // messages, a lazy stack can land entirely beyond the last row.
                VStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 1).id("start")
                    if state.chat.more {
                        Button("↑ Load earlier messages") {
                            follow = false
                            state.historyCount += 40
                            state.perform(.chat)
                        }.buttonStyle(.plain).foregroundStyle(Ink.blue)
                    }
                    if let note = state.chat.note { Text(note).foregroundStyle(Ink.amber) }
                    if lines.isEmpty && state.chat.note == nil {
                        Text("No saved messages in this view").foregroundStyle(Ink.muted)
                    }
                    ForEach(lines) { line in
                        if let agent = party.members.first(where: { $0.id == line.member }) {
                            message(line, agent, party)
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }.padding(.horizontal, 13).padding(.vertical, 9)
            }.font(.system(size: 12))
                .onChange(of: lines.last?.id, initial: true) { _, _ in
                    if follow { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: earlier) { _, requested in
                    if requested {
                        proxy.scrollTo("start", anchor: .top)
                        earlier = false
                    }
                }
                .onChange(of: follow) { _, on in if on { proxy.scrollTo("end", anchor: .bottom) } }
        }
        .id(TranscriptID(party: party.key, member: member, tools: tools, empty: lines.isEmpty))
    }
    private func message(_ line: ChatLine, _ agent: Agent, _ party: Party) -> some View {
        let user = line.label == "User"
        let color = user ? Ink.text : tint(agent, party)
        let sender = user ? "You" : line.label == "Input" ? "Input → " + party.name(agent) : party.name(agent)
        let dest = party.members.first { $0.id == line.target }.map { party.name($0) } ?? safeText(line.target, 60)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if line.tool { Image(systemName: "terminal").foregroundStyle(Ink.muted) }
                Text(verbatim: sender).foregroundStyle(color).fontWeight(.semibold).help(agent.hover)
                if !dest.isEmpty { Text(verbatim: "→ " + dest).foregroundStyle(Ink.soft).lineLimit(1) }
                if !user && line.label != "Input" && !line.label.isEmpty {
                    Text(verbatim: line.label).foregroundStyle(Ink.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(line.time.formatted(date: .omitted, time: .standard)).monospacedDigit().foregroundStyle(
                    Ink.muted
                ).font(.system(size: 10))
            }.font(.system(size: 11.5))
            if !line.body.isEmpty {
                Text(verbatim: line.body).font(
                    .system(size: line.tool ? 11 : 12.5, design: line.tool ? .monospaced : .default)
                )
                .foregroundStyle(line.tool ? Ink.soft : Ink.text).lineSpacing(1.5).lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }.padding(.leading, 9).overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1).fill(color.opacity(line.tool ? 0.18 : 0.45)).frame(width: 2)
        }
    }

    private var footer: some View {
        HStack(spacing: 7) {
            Button {
                tools.toggle()
            } label: {
                Label("Tools", systemImage: "terminal")
            }.buttonStyle(.plain).foregroundStyle(tools ? Ink.mint : Ink.soft)
            Spacer()
            if state.chat.more && !state.privacy {
                Button("Earlier ↑") {
                    earlier = true
                    follow = false
                    state.historyCount += 40
                    state.perform(.chat)
                }.buttonStyle(.plain).foregroundStyle(Ink.blue)
            }
            PanelButton(symbol: "arrow.down.to.line", title: "Follow new messages", selected: follow) {
                follow.toggle()
            }
            PanelButton(symbol: state.privacy ? "eye.slash" : "eye", title: "Toggle task text") {
                state.perform(.toggleText)
            }
            PanelButton(symbol: "ellipsis", title: "Options and quit", size: 14) { state.perform(.menu) }
        }.font(.system(size: 11)).padding(.leading, 14).padding(.trailing, 9).frame(height: 33).background(
            Ink.head)
    }
}
