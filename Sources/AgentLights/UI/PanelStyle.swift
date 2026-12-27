import AppKit
import SwiftUI

typealias ViewFlag = SwiftUI.State<Bool>

enum Ink {
    static let bg = Color(hex: 0x191B20), head = Color(hex: 0x202329), text = Color(hex: 0xF2F4F7)
    static let soft = Color(hex: 0xBDC1CC), muted = Color(hex: 0x959BA9)
    static let line = Color.white.opacity(0.075), mint = Color(hex: 0x64E8B1)
    static let amber = Color(hex: 0xFFBE66), blue = Color(hex: 0x86B5FF)
}
extension Color {
    init(hex: Int) {
        self.init(
            .sRGB, red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

extension Provider {
    var icon: String {
        switch self {
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "sparkles"
        case .hermes: return "paperplane.fill"
        }
    }
    var accent: Color {
        switch self {
        case .codex: return Color(hex: 0xC1B4FF)
        case .gemini: return Color(hex: 0x86BEFF)
        case .hermes: return Color(hex: 0xFFB475)
        }
    }
}
extension Activity {
    var color: Color {
        switch self {
        case .working: return Ink.mint
        case .waiting: return Ink.amber
        case .quiet, .recent: return Ink.blue
        case .idle: return Ink.muted
        case .error: return Color(hex: 0xFF8484)
        }
    }
    var hint: String {
        switch self {
        case .working: return "The source reports a running task"
        case .waiting: return "Waiting for a step or input"
        case .quiet: return "Still marked busy without updates for 30 minutes"
        case .recent: return "Recent changes, running status unconfirmed"
        case .idle: return "No current activity reported"
        case .error: return "A task failed or data is unavailable"
        }
    }
}
