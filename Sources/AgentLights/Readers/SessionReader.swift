import Foundation

final class SessionReader {
    private let codex = CodexReader()
    private let gemini = GeminiReader()
    private let hermes = HermesReader()

    func poll(home: URL, now: Date = Date()) -> Snapshot {
        let sources: [(Provider, Feed)] = [
            (.codex, codex.read(home: home, now: now)),
            (.gemini, gemini.read(home: home, now: now)),
            (.hermes, hermes.read(home: home, now: now)),
        ]
        var snapshot = Snapshot(time: now)
        var seen = Set<String>()
        for (provider, feed) in sources {
            snapshot.notes[provider] = feed.note
            for agent in feed.agents where seen.insert(agent.key).inserted {
                snapshot.items.append(agent.cleaned())
                if provider == .gemini, gemini.isCLIConversation(id: agent.id, home: home) {
                    snapshot.cliIDs.insert(agent.id)
                }
            }
        }
        snapshot.items.sort {
            if $0.activity != $1.activity { return $0.activity.priority < $1.activity.priority }
            if $0.updated != $1.updated { return $0.updated > $1.updated }
            return $0.key < $1.key
        }
        return snapshot
    }
}
