import Foundation

struct Party: Identifiable {
    let id: String
    let members: [Agent]
    var lead: Agent { members[0] }
    var active: Bool { members.contains { $0.activity.live } }
    var title: String {
        let text = lead.task
        return text.isEmpty || text.hasPrefix("@file:")
            ? lead.displayName + " · " + String(lead.id.suffix(5)) : text
    }
    func name(_ agent: Agent) -> String {
        if agent.id == id { return "Lead" }
        if agent.provider != .hermes { return agent.displayName }
        let index = members.firstIndex { $0.id == agent.id } ?? 0
        let model = agent.model.components(separatedBy: "-").first?.components(separatedBy: " ").first ?? ""
        let short =
            agent.model.hasPrefix("Agent-Venus") || agent.model.hasPrefix("Agent Venus")
            ? "Venus" : model.isEmpty ? "Agent" : String(model.prefix(12))
        return short + " " + String(index)
    }
    var key: String { lead.provider.rawValue + "/" + id }
    static func group(_ snapshot: Snapshot) -> [Party] {
        let agents = snapshot.items.filter { $0.updated != .distantPast }
        let byKey = Dictionary(agents.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let families = Dictionary(grouping: agents) { agent in
            var a = agent
            var seen = Set<String>()
            while !a.parent.isEmpty, seen.insert(a.key).inserted,
                let next = byKey[a.provider.rawValue + "/" + a.parent]
            { a = next }
            return a.key
        }
        return families.compactMap { key, rows -> Party? in
            guard let lead = byKey[key] else { return nil }
            return Party(id: lead.id, members: [lead] + rows.filter { $0.id != lead.id }.sorted { $0.id < $1.id })
        }.sorted {
            if $0.active != $1.active { return $0.active }
            if ($0.members.count > 1) != ($1.members.count > 1) { return $0.members.count > 1 }
            let a = $0.members.map(\.updated).max()!
            let b = $1.members.map(\.updated).max()!
            return a == b ? $0.key < $1.key : a > b
        }
    }
}
struct ChatLine: Identifiable, Equatable {
    let id: String, member: String, time: Date, label: String, body: String
    var tool = false
    var target = ""
}
struct ChatPage: Equatable {
    var lines = [ChatLine]()
    var more = false
    var note: String?
}
