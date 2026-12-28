import Foundation

enum Provider: String, CaseIterable, Codable {
    case codex = "Codex"
    case gemini = "Gemini"
    case hermes = "Hermes"
}

enum Activity: String, Codable {
    case working, waiting, quiet, recent, idle, error
}

struct Agent: Codable {
    let id: String  // stable per session within a provider
    let provider: Provider
    let name: String  // short human-friendly name, agent or project
    let task: String  // one line plain text
    let activity: Activity
    let updated: Date
    var model = ""
    var harness = ""
    var parent = ""
    var inferred = false

    var hover: String {
        (harness.isEmpty ? provider.rawValue : harness) + "\nModel · " + (model.isEmpty ? "Not reported" : model)
            + (inferred ? "\nParty inferred from launch time and folder" : "")
    }
}

struct Feed {
    let agents: [Agent]
    let note: String?  // short reader status if unavailable, e.g. "No local sessions"
    init(_ agents: [Agent], note: String? = nil) {
        self.agents = agents
        self.note = note
    }
}

extension Activity {
    var live: Bool { self == .working || self == .waiting }
    var label: String {
        switch self {
        case .working: return "Working"
        case .waiting: return "Waiting"
        case .quiet: return "Quiet"
        case .recent: return "Recent"
        case .idle: return "Idle"
        case .error: return "Error"
        }
    }
    var priority: Int {
        switch self {
        case .waiting: return 0
        case .working: return 1
        case .quiet: return 2
        case .error: return 3
        case .recent: return 4
        case .idle: return 5
        }
    }
}

extension Agent {
    var key: String { provider.rawValue + "/" + id }
    var displayName: String { name.isEmpty ? provider.rawValue : name }
    func cleaned() -> Agent {
        Agent(
            id: id, provider: provider, name: safeText(name, 72), task: safeText(task, 280),
            activity: activity, updated: updated, model: model, harness: safeText(harness, 140), parent: parent,
            inferred: inferred)
    }
}
