import SwiftUI
import Charts

/// Lab Monitor's visual system.
///
/// Structure follows calm desktop apps like Claude's: the sidebar sits on the
/// window frame, content lives on one rounded canvas, and sections are soft
/// borderless wells. Tomato red is the only accent.
/// Status colours always ship with an icon + word, never colour alone.
enum Theme {
    // MARK: Surfaces
    static let frame = dynamic(light: 0xF2F1EE, dark: 0x18181A)       // window + sidebar
    static let panel = dynamic(light: 0xFFFFFF, dark: 0x222225)       // the content canvas
    static let well = dynamic(light: 0xF7F6F3, dark: 0x2A2A2E)        // sections on the canvas
    static let hover = dynamicAlpha(light: (0x000000, 0.04), dark: (0xFFFFFF, 0.05))
    static let selection = dynamicAlpha(light: (0x000000, 0.07), dark: (0xFFFFFF, 0.09))
    static let hairline = dynamicAlpha(light: (0x000000, 0.07), dark: (0xFFFFFF, 0.07))
    static let grid = dynamic(light: 0xE6E5E1, dark: 0x35353B)        // chart gridlines
    static let axis = dynamic(light: 0xC9C8C2, dark: 0x46464D)

    // MARK: Spacing (one scale everywhere)
    static let gap: CGFloat = 20          // between sections
    static let pad: CGFloat = 20          // inside a section
    static let margin: CGFloat = 28       // canvas edge
    static let radius: CGFloat = 14

    // MARK: Brand
    static let accent = dynamic(light: 0xD13438, dark: 0xF2706F)
    /// Fills behind white text (primary buttons): deep enough for 4.5:1 contrast in both modes.
    static let accentFill = dynamic(light: 0xD13438, dark: 0xD13438)
    static let accentSoft = dynamicAlpha(light: (0xD13438, 0.10), dark: (0xF2706F, 0.16))

    // MARK: Status (fixed, never themed)
    static let good = Color(hex: 0x0CA30C)
    static let warning = Color(hex: 0xE59A00)
    static let serious = Color(hex: 0xEC835A)
    static let critical = Color(hex: 0xD03B3B)

    // MARK: Chart series (validated order; see dataviz skill)
    static let series1 = dynamic(light: 0x2A78D6, dark: 0x3987E5)   // blue
    static let series2 = dynamic(light: 0xEB6834, dark: 0xD95926)   // orange
    static let series3 = dynamic(light: 0x1BAF7A, dark: 0x199E70)   // aqua (needs visible labels on light)
    static let series4 = dynamic(light: 0xEDA100, dark: 0xC98500)   // yellow
    static let series5 = dynamic(light: 0xE87BA4, dark: 0xD55181)   // magenta
    /// Fixed order, validated for colour-blind separation in both modes. Max 5 series per chart.
    static let series = [series1, series2, series3, series4, series5]

    // MARK: Type
    static let pageTitle = Font.system(size: 26, weight: .regular, design: .serif)
    static let body = Font.system(size: 14)
    static let readout = Font.system(size: 28, weight: .semibold)
    static let panelTitle = Font.system(size: 15, weight: .semibold)
    static let label = Font.system(size: 13)
    static let mono = Font.system(size: 12.5, design: .monospaced)

    // MARK: Helpers
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }

    private static func dynamicAlpha(light: (UInt32, CGFloat), dark: (UInt32, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: dark.0).withAlphaComponent(dark.1)
                : NSColor(hex: light.0).withAlphaComponent(light.1)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

// MARK: - Chart styling

/// Solid hairline grid, quiet axis labels, times that suit the window, and an x-axis that
/// always spans the whole chart window in real clock time. Applied to every time chart.
struct BenchTimeAxes: ViewModifier {
    @Environment(AppSettings.self) private var settings
    var yFormat: (Double) -> String

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: settings.chartDomain())
            // Samples carry the Pi's clock and the axis ends at this Mac's "now". Charts doesn't
            // clip marks outside the domain, so a Pi clock running ahead drew lines past the edge.
            .chartPlotStyle { $0.clipped() }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.grid)
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            // Explicit Color: .secondary would inherit the series colour inside a chart.
                            Text(Fmt.axisTime(window: settings.chartWindow).string(from: d)).font(.caption2).foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.grid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(yFormat(v)).font(.caption2).foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
    }
}

extension View {
    func benchTimeAxes(_ yFormat: @escaping (Double) -> String) -> some View {
        modifier(BenchTimeAxes(yFormat: yFormat))
    }
}

/// Picks one unit for a whole rate chart (so the axis never reads "0.03 Mb/s").
struct RateScale {
    let divisor: Double
    let unit: String

    /// `peakBytesPerSec` is the largest value on the chart.
    init(peakBytesPerSec: Double) {
        let bits = peakBytesPerSec * 8
        switch bits {
        case ..<1_000_000: (divisor, unit) = (1_000 / 8, "kb/s")
        case ..<1_000_000_000: (divisor, unit) = (1_000_000 / 8, "Mb/s")
        default: (divisor, unit) = (1_000_000_000 / 8, "Gb/s")
        }
    }

    func value(_ bytesPerSec: Double) -> Double { bytesPerSec / divisor }
}
