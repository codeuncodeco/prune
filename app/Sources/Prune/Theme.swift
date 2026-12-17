import PruneKit
import SwiftUI

/// One palette: dusk plum, rose, and chartreuse where it counts.
enum Theme {
    static let ground = Color(hex: 0x2A1521) // matches the bottom of the meadow
    static let surface = Color(hex: 0x3A2030)
    static let raised = Color(hex: 0x4C2C3F)
    static let line = Color(hex: 0x68445A)
    static let text = Color(hex: 0xFFF3EA)
    static let quiet = Color(hex: 0xDDBCC6)
    static let leaf = Color(hex: 0xCFE534)
    static let leafInk = Color(hex: 0x222B08) // text on leaf
    static let pollen = Color(hex: 0xF5BE5A)
    static let petal = Color(hex: 0xFF9FB2)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The one loud button on screen.
struct LeafButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.leafInk)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(Theme.leaf.opacity(configuration.isPressed ? 0.8 : 1), in: .rect(cornerRadius: 9))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
    }
}

struct SoftButtonStyle: ButtonStyle {
    var height: CGFloat = 36
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(height: height)
            .background(configuration.isPressed || hovering ? Theme.raised : Theme.surface, in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line.opacity(0.7)) }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
            .onHover { hovering = $0 && isEnabled }
    }
}

extension Int {
    /// "4.2 MB"
    var asFileSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

extension Output {
    /// "−74%", or "+12%" when a conversion made it bigger.
    var change: String { changeLabel(saving) }
}

/// Whole percent, but never a nonsensical "100% smaller".
func wholePercent(_ saving: Double) -> Int {
    let percent = Int((abs(saving) * 100).rounded())
    return saving > 0 ? min(percent, 99) : percent
}

func changeLabel(_ saving: Double) -> String {
    let percent = wholePercent(saving)
    return percent == 0 ? "0%" : (saving > 0 ? "−" : "+") + "\(percent)%"
}

