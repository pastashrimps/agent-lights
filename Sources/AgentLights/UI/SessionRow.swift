import SwiftUI

struct SessionRow: View {
    let agent: Agent
    let open: Bool
    let privacy: Bool
    let cli: Bool
    let perform: (PanelAction) -> Void
    let toggle: () -> Void
    @ViewFlag private var over = false

    private var topLine: some View {
        HStack(spacing: 6) {
            Text(verbatim: agent.displayName)
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text)
                .lineLimit(open ? 2 : 1).truncationMode(.middle)
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                Light(activity: agent.activity).id(agent.activity)
                Text(agent.activity.label)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(agent.activity.color)
            }.fixedSize().help(agent.activity.hint)
        }
    }

    private var taskLine: some View {
        let label: String = privacy ? "Task hidden" : (agent.task.isEmpty ? "No task description" : agent.task)
        let maxLines: Int? = open ? nil : 1
        return Text(verbatim: label)
            .font(.system(size: 12)).lineLimit(maxLines)
            .foregroundStyle(privacy ? Ink.muted : Ink.soft)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var details: some View {
        HStack(spacing: 6) {
            Text(agent.provider.rawValue).foregroundStyle(agent.provider.accent)
            if agent.updated.timeIntervalSince1970 > 0 {
                Text("·")
                Text(agent.updated.formatted(date: .abbreviated, time: .shortened))
            }
            Spacer()
            Image(systemName: "chevron.up").font(.system(size: 9, weight: .semibold))
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.muted).padding(.top, 4)
    }

    private var icon: some View {
        let color: Color = agent.provider.accent
        return Image(systemName: agent.provider.icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 30, height: 30)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            .padding(.top, 2).accessibilityHidden(true)
    }
    private var hasActions: Bool { cli && open && (agent.activity == .idle || agent.activity == .waiting) }
    private var buttons: some View {
        HStack(spacing: 8) {
            Button {
                perform(.resume(agent))
            } label: {
                Label("Resume", systemImage: "terminal")
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Color.white.opacity(0.095), in: RoundedRectangle(cornerRadius: 7))
            }.help("Open this conversation in Terminal without sending a message")
            if agent.activity == .idle {
                Button {
                    perform(.review(agent))
                } label: {
                    Label("Keep working…", systemImage: "play.fill")
                        .foregroundStyle(Ink.mint)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Ink.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                }.help("Review a goal to finish this task in the background")
            }
            Spacer(minLength: 0)
        }.font(.system(size: 11.5, weight: .medium)).buttonStyle(.plain)
            .padding(.leading, 54).padding(.bottom, 10)
            .background(Color.white.opacity(0.055))
    }
    private var label: some View {
        let opacity: Double = open ? 0.055 : (over ? 0.034 : 0.001)
        let inset: CGFloat = open ? 10 : 0
        return HStack(alignment: .top, spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                topLine
                taskLine
                if open { details }
            }
        }.padding(.horizontal, 14)
            .frame(minHeight: 52, alignment: .center)
            .padding(.vertical, inset)
            .background(Color.white.opacity(opacity))
            .contentShape(Rectangle())

    }
    var body: some View {
        let parts: [String] = [
            agent.provider.rawValue, agent.displayName, agent.activity.label, privacy ? "" : agent.task,
        ]
        let hint: String = open ? "Collapse details" : "Expand details"
        return VStack(spacing: 0) {
            Button(action: toggle) { label }
                .buttonStyle(.plain).help(agent.hover).onHover { over = $0 }
                .accessibilityLabel(parts.joined(separator: ", "))
                .accessibilityHint(hint)
            if hasActions { buttons }
        }.overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 0.5).padding(.leading, 54) }
    }
}
