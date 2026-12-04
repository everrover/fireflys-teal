import SwiftUI

struct Heading: View {
    @Environment(\.palette) private var palette
    let title: String
    var description: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Fonts.text(30, bold: true)).tracking(-1.2).foregroundStyle(palette.emphasis)
            if let description { Text(description).font(Fonts.text(13)).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum TagTone { case normal, accent, dark, danger, ok }
struct Tag: View {
    @Environment(\.palette) private var palette
    let text: String
    var tone: TagTone = .normal
    var body: some View {
        let ok = palette.isDark ? Color(red: 0.24, green: 0.86, blue: 0.52) : Color(red: 0.10, green: 0.48, blue: 0.26)
        let ink: Color = switch tone { case .danger: palette.danger; case .dark: palette.muted; case .ok: ok; default: palette.emphasis }
        let fill: Color = switch tone { case .accent: palette.highlight; case .dark: palette.surface; case .danger: palette.dangerBg; default: .clear }
        let line: Color = switch tone { case .accent: palette.highlightLine; case .danger: palette.dangerLine; case .ok: ok.opacity(0.5); default: palette.line }
        Text(text.uppercased()).font(Fonts.mono(9, bold: true)).tracking(0.6).foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(fill, in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(line, lineWidth: 1))
    }
}

struct EmptyState: View {
    @Environment(\.palette) private var palette
    let symbol: String, title: String, text: String
    var body: some View {
        VStack(spacing: 10) {
            Text(symbol).font(Fonts.text(44, bold: true)).foregroundStyle(palette.emphasis)
            Text(title).font(Fonts.text(18, bold: true)).foregroundStyle(palette.emphasis)
            Text(text).font(Fonts.text(13)).foregroundStyle(palette.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .padding(.vertical, 35).padding(.horizontal, 20).frame(maxWidth: .infinity)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

struct SectionTitle: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        HStack(spacing: 10) { Text(text.uppercased()).font(Fonts.mono(10, bold: true)).tracking(1.2).foregroundStyle(palette.muted); Rectangle().fill(palette.line).frame(height: 1) }
            .padding(.top, 10)
    }
}

struct FieldLabel: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View { Text(text.uppercased()).font(Fonts.mono(10, bold: true)).tracking(1).foregroundStyle(palette.muted) }
}

struct Hint: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View { Text(text).font(Fonts.text(12)).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true) }
}

struct Notice: View {
    @Environment(\.palette) private var palette
    let text: String
    var danger = false
    var body: some View {
        Text(text).font(Fonts.text(13)).foregroundStyle(danger ? palette.danger : palette.ink).fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(danger ? palette.dangerBg : palette.highlight, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(danger ? palette.dangerLine : palette.highlightLine, lineWidth: 1))
    }
}

struct ProgressBar: View {
    @Environment(\.palette) private var palette
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.surface)
                Capsule().fill(palette.primaryFill).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }.frame(height: 8).accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
    }
}

let stateLabels = ["connecting": "Connecting", "awaiting-receiver": "Waiting for receiver", "sending": "Sending", "interrupted": "Interrupted", "completed": "Completed", "partial": "Partly sent", "failed": "Failed", "rejected": "Declined", "cancelled": "Cancelled", "verifying": "Verifying", "awaiting-user": "Needs your answer", "accepted": "Receiving", "expired": "Expired"]
func stateTone(_ state: String) -> TagTone { state == "completed" ? .ok : ["failed", "rejected", "cancelled", "expired", "partial", "interrupted"].contains(state) ? .danger : .accent }
