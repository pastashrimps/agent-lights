import SwiftUI

enum PanelAction {
    case pin, mini, hide, menu, refresh, projects, chat, toggleText
    case resume(Agent)
    case review(Agent)
    case start(ContinuationPlan)
}

final class ViewState: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var projects = false
    @Published var parties: [Party] = []
    @Published var selectedParty: String?
    @Published var chat = ChatPage()
    @Published var historyCount = 40
    var party: Party? { parties.first { $0.key == selectedParty } ?? parties.first }
    func choose(_ p: Party) {
        selectedParty = p.key
        historyCount = 40
        chat = ChatPage()
        perform(.chat)
    }
    @Published var pinned = true
    @Published var mini = false
    @Published var privacy = false
    @Published var activeOnly = false
    @Published var provider: Provider?
    @Published var query = ""
    @Published var focusSearch = 0
    @Published var expanded: String?
    @Published var review: ContinuationPlan?
    @Published var issue: ResumeIssue?
    func dismiss() {
        review = nil
        issue = nil
    }
    var perform: (PanelAction) -> Void = { _ in }
    static let width = CGFloat(336)
    var height: CGFloat { mini ? 84 : projects ? 442 : 326 }
    var rows: [Agent] {
        snapshot.filtered(provider: provider, search: query, live: activeOnly, privacy: privacy)
    }
    func clear() {
        provider = nil
        query = ""
        activeOnly = false
        expanded = nil
    }
}
