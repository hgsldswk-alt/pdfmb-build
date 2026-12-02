import SwiftUI

enum Theme {
    static let ink = color(0x2E2321)
    static let muted = color(0x6A5650)
    static let wine = color(0x9E2B3A)
    static let deepWine = color(0x782331)
    static let cream = color(0xF6EBDD)
    static let screen = color(0xFAF8F5)
    static let sand = color(0xE9DFD5)
    static let rose = color(0xF8E8EA)
    static let blue = color(0xE7EEF3)
    static let blueInk = color(0x38576B)
    static let sage = color(0xE7EFE4)
    static let sageInk = color(0x37533D)
    static let apricot = color(0xF7E9D9)
    static let apricotInk = color(0x77512B)
    static let hero = LinearGradient(colors: [color(0xFAF0E3), cream, color(0xF0DCDC)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
}

extension View {
    func surface<S: ShapeStyle>(_ fill: S, radius: CGFloat = 18, border: Color = Theme.sand) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return background(fill, in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: Color.black.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}

struct ActionButton: View {
    let title: String
    let icon: String
    let id: String
    var secondary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(secondary ? .subheadline.weight(.semibold) : .headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 8)
                .foregroundStyle(secondary ? Theme.deepWine : .white)
                .background(secondary ? Theme.rose : Theme.wine, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct ToolButton: View {
    let title: String
    let icon: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(Theme.deepWine)
                .background(Theme.rose, in: RoundedRectangle(cornerRadius: 13))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct IconBadge: View {
    let icon: String
    let fill: Color
    let ink: Color
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(fill, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let title: String
    let icon: String
    var success = true

    var body: some View {
        Label(title, systemImage: icon)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .foregroundStyle(success ? Theme.sageInk : Theme.apricotInk)
            .background(success ? Theme.sage : Theme.apricot, in: Capsule())
    }
}

struct Heading: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let note {
                Text(note).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
    }
}

struct EntryRow: View {
    let entry: Entry
    var alternate = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconBadge(icon: "doc.richtext", fill: alternate ? Theme.apricot : Theme.blue,
                          ink: alternate ? Theme.apricotInk : Theme.blueInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if let result = entry.result {
                        Text(L.f("recent.detail", Limit.number(result.inputBytes), Limit.label(result.outputBytes),
                                 result.pageCount)).font(.caption2).foregroundStyle(Theme.muted)
                    } else if let issue = entry.issue {
                        Text(issue.message).font(.caption2).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                StatusPill(title: L.t(status), icon: entry.result?.canExport == true ? "checkmark" : "exclamationmark",
                           success: entry.result?.canExport == true)
            }
            .frame(minHeight: 63)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("entry-\(entry.id.uuidString)")
    }

    private var status: String {
        if let result = entry.result {
            if result.quality != nil { return result.canExport ? "result.complete" : "quality.noCopy" }
            return result.fits ? "result.pass" : "result.over"
        }
        return entry.issue == .cancelled ? "result.cancelled" : "result.failed"
    }
}
