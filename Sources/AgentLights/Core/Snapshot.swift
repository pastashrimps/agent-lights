import Foundation

struct Snapshot {
    var items: [Agent] = []
    var notes: [Provider: String] = [:]
    var cliIDs = Set<String>()
    var time: Date?
    var working: Int { items.filter { $0.activity == .working }.count }
    var waiting: Int { items.filter { $0.activity == .waiting }.count }

    func filtered(provider: Provider?, search: String, live: Bool, privacy: Bool) -> [Agent] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = items.filter { row in
            guard provider == nil || provider == row.provider else { return false }
            guard !live || row.activity.live || row.activity == .quiet else { return false }
            return query.isEmpty || row.name.localizedCaseInsensitiveContains(query)
                || row.provider.rawValue.localizedCaseInsensitiveContains(query)
                || (!privacy && row.task.localizedCaseInsensitiveContains(query))
        }
        // Make each idle provider easy to find without pushing a live agent down.
        if provider != nil || !query.isEmpty || live { return rows }
        var seen = Set<Provider>()
        var first: [Agent] = []
        var rest: [Agent] = []
        for row in rows {
            let fresh = seen.insert(row.provider).inserted
            if fresh || row.activity != .idle { first.append(row) } else { rest.append(row) }
        }
        return first + rest
    }

    func json(showTasks: Bool) throws -> Data {
        let groups: [[String: Any]] = Provider.allCases.map { p in
            let own = items.filter { $0.provider == p }
            var group: [String: Any] = [
                "source": p.rawValue,
                "working": own.filter { $0.activity == .working }.count,
                "waiting": own.filter { $0.activity == .waiting }.count,
                "quiet": own.filter { $0.activity == .quiet }.count,
                "recent": own.filter { $0.activity == .recent }.count,
                "errors": own.filter { $0.activity == .error }.count,
                "listed": own.count,
            ]
            if let note = notes[p] { group["note"] = note }
            if showTasks {
                group["active_agents"] = own.filter { $0.activity.live }.map {
                    ["name": $0.displayName, "status": $0.activity.rawValue, "task": $0.task]
                }
            }
            return group
        }
        return try JSONSerialization.data(withJSONObject: groups, options: [.prettyPrinted, .sortedKeys])
    }
}
