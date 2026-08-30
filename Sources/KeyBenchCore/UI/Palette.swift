import SwiftUI

/// A colour scheme. Everything visual reads from one of these, so adding a theme is
/// adding a value here rather than touching any view.
public struct Palette: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let isDark: Bool

    public let background: Color
    public let surface: Color
    /// Text already typed correctly, and general foreground.
    public let correct: Color
    /// Text not yet reached.
    public let untyped: Color
    public let incorrect: Color
    /// Characters typed past the end of a word.
    public let extra: Color
    public let accent: Color
    public let good: Color

    public init(id: String, name: String, isDark: Bool, background: Color, surface: Color,
                correct: Color, untyped: Color, incorrect: Color, extra: Color,
                accent: Color, good: Color) {
        self.id = id; self.name = name; self.isDark = isDark
        self.background = background; self.surface = surface
        self.correct = correct; self.untyped = untyped; self.incorrect = incorrect
        self.extra = extra; self.accent = accent; self.good = good
    }

    /// Blue (fast) through to red (slow), for the latency heatmap.
    public func latencyColor(_ t: Double) -> Color {
        let x = max(0, min(1, t))
        return Color(hue: 0.58 - 0.58 * x, saturation: 0.72, brightness: isDark ? 0.85 : 0.72)
    }

    /// Transparent (no errors) through to the incorrect colour.
    public func errorColor(_ rate: Double) -> Color {
        incorrect.opacity(max(0, min(1, rate * 4)))
    }
}

private func rgb(_ r: Int, _ g: Int, _ b: Int) -> Color {
    Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
}

public enum Palettes {
    public static let carbon = Palette(
        id: "carbon", name: "Carbon", isDark: true,
        background: rgb(24, 24, 26), surface: rgb(34, 34, 37),
        correct: rgb(232, 232, 236), untyped: rgb(104, 104, 112),
        incorrect: rgb(229, 74, 74), extra: rgb(150, 56, 56),
        accent: rgb(250, 191, 45), good: rgb(74, 184, 112))

    public static let paper = Palette(
        id: "paper", name: "Paper", isDark: false,
        background: rgb(248, 247, 243), surface: rgb(238, 236, 230),
        correct: rgb(32, 32, 34), untyped: rgb(168, 166, 160),
        incorrect: rgb(198, 48, 48), extra: rgb(158, 92, 92),
        accent: rgb(196, 132, 18), good: rgb(38, 138, 78))

    public static let midnight = Palette(
        id: "midnight", name: "Midnight", isDark: true,
        background: rgb(16, 20, 34), surface: rgb(26, 32, 50),
        correct: rgb(222, 230, 248), untyped: rgb(92, 104, 138),
        incorrect: rgb(240, 100, 128), extra: rgb(150, 66, 84),
        accent: rgb(112, 168, 255), good: rgb(80, 200, 168))

    public static let terminal = Palette(
        id: "terminal", name: "Terminal", isDark: true,
        background: rgb(12, 16, 12), surface: rgb(20, 28, 20),
        correct: rgb(198, 240, 198), untyped: rgb(70, 100, 70),
        incorrect: rgb(255, 96, 80), extra: rgb(150, 60, 50),
        accent: rgb(80, 230, 120), good: rgb(80, 230, 120))

    public static let sepia = Palette(
        id: "sepia", name: "Sepia", isDark: false,
        background: rgb(244, 236, 220), surface: rgb(234, 224, 204),
        correct: rgb(60, 46, 32), untyped: rgb(174, 158, 134),
        incorrect: rgb(178, 58, 40), extra: rgb(146, 100, 74),
        accent: rgb(176, 110, 34), good: rgb(84, 124, 62))

    public static let nord = Palette(
        id: "nord", name: "Nord", isDark: true,
        background: rgb(46, 52, 64), surface: rgb(59, 66, 82),
        correct: rgb(216, 222, 233), untyped: rgb(106, 116, 136),
        incorrect: rgb(191, 97, 106), extra: rgb(132, 78, 84),
        accent: rgb(136, 192, 208), good: rgb(163, 190, 140))

    public static let all: [Palette] = [carbon, midnight, nord, terminal, paper, sepia]

    public static func named(_ id: String) -> Palette {
        all.first { $0.id == id } ?? carbon
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palettes.carbon
}

public extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}
