import AppKit
import SwiftUI
import WindCore

extension SessionCategory {
    var color: Color {
        switch self {
        case .soloPlaning, .soloEast: return .green
        case .soloManeuvers: return .blue
        case .clubOnly: return .orange
        case .ashore: return .gray
        }
    }

    var nsColor: NSColor {
        switch self {
        case .soloPlaning, .soloEast: return .systemGreen
        case .soloManeuvers: return .systemBlue
        case .clubOnly: return .systemOrange
        case .ashore: return .systemGray
        }
    }

    var symbol: String {
        switch self {
        case .soloPlaning: return "figure.sailing"
        case .soloManeuvers: return "arrow.triangle.2.circlepath"
        case .soloEast: return "wind"
        case .clubOnly: return "person.2"
        case .ashore: return "house"
        }
    }
}

enum Format {
    static let paris = TimeZone(identifier: "Europe/Paris")!

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.timeZone = paris
        f.dateFormat = pattern
        return f
    }

    static let hour = formatter("HH:mm")
    static let day = formatter("EEEE d MMMM")
    static let shortDay = formatter("EEE d")
    static let stamp = formatter("EEE d MMM HH:mm")
    static let shortDate = formatter("EEE d MMM")

    static func dayTitle(_ d: Date) -> String {
        let s = day.string(from: d)
        return s.prefix(1).uppercased() + s.dropFirst()
    }
    static func range(_ a: Date, _ b: Date) -> String { "\(shortDay.string(from: a)) \(hour.string(from: a))–\(hour.string(from: b))" }
    static func lessonTime(_ o: LessonOption) -> String { range(o.start, o.end) }
    static func slotTime(_ s: Slot) -> String { range(s.start, s.end) }
    static func knots(_ v: Double) -> String { String(Int(v.rounded())) }
    /// One decimal, French comma.
    static func one(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))
    }
    static func wave(_ v: Double?) -> String { v.map { String(format: "%.1f m", $0) } ?? "—" }
}

/// Arrow pointing where the wind blows to (meteorological direction is "from").
struct WindArrow: View {
    var degrees: Double
    var body: some View {
        Image(systemName: "arrow.down")
            .rotationEffect(.degrees(degrees))
            .accessibilityLabel("Vent de \(Compass.name(degrees))")
    }
}

struct DirectionLabel: View {
    var degrees: Double
    var sector: SectorLabel
    var body: some View {
        HStack(spacing: 4) {
            WindArrow(degrees: degrees)
            Text("\(Int(degrees))° \(Compass.name(degrees))")
            Text("· \(sector.text)").foregroundStyle(.secondary)
        }
    }
}

struct SectorLabel { var text: String }

extension WindSector { var tag: SectorLabel { SectorLabel(text: label) } }

struct Disclaimer: View {
    var body: some View {
        Text("Aide à la décision. Vérifier sur place (vent réel, drapeaux, vigilance Météo-France). Téléphone en pochette étanche — urgence en mer : 196.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension LessonRating {
    var color: Color {
        switch self {
        case .ideal: return .green
        case .good: return .teal
        case .light: return .blue
        case .tooLight: return .gray
        case .notNavigable: return .red
        case .unavailable: return .secondary
        }
    }
}

enum MenuBarIcon {
    /// Green when going out alone is possible, orange for club only; gray stays a
    /// template so it follows the menu bar appearance.
    static func image(for category: SessionCategory) -> NSImage {
        let base = NSImage(systemSymbolName: "wind", accessibilityDescription: category.label)!
        if category == .ashore {
            base.isTemplate = true
            return base
        }
        // White symbol on a filled pill: stands out on light and dark menu bars alike.
        let fill = category == .clubOnly
            ? NSColor(calibratedRed: 0.85, green: 0.42, blue: 0.0, alpha: 1)
            : NSColor(calibratedRed: 0.05, green: 0.55, blue: 0.2, alpha: 1)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let symbol = base.withSymbolConfiguration(config) ?? base
        let size = NSSize(width: symbol.size.width + 10, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            symbol.draw(in: NSRect(x: (rect.width - symbol.size.width) / 2, y: (rect.height - symbol.size.height) / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = category.label
        return image
    }
}
