import Foundation

/// A launch can only be prepared for a real, local Antigravity CLI conversation.
/// A title or message is never part of a shell command or the continuation prompt.
struct ContinuationPlan {
    static let instruction =
        "Check my last request and prior progress. Finish only unfinished work within its original scope. Verify the result. Stop if done, blocked, or waiting for my input."
    let agent: Agent
    let directory: URL
    let binary: URL
    let uuid: String

}

enum ResumeIssue: Error {
    case unavailable, changed, uninstalled, launching, failed
    var message: String {
        switch self {
        case .unavailable:
            return
                "This session can’t resume safely. Its original folder may be missing, or the conversation may be busy or part of another task."
        case .changed: return "The session changed. Check its latest status before continuing."
        case .uninstalled: return "Antigravity CLI (agy) was not found on this Mac."
        case .launching: return "This conversation was just opened. Check Terminal before trying again."
        case .failed: return "Couldn’t open Terminal. Check that Terminal is available and try again."
        }
    }
}
