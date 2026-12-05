import SwiftUI

/// The fileER mark: an "E" whose middle bar is an arrow (same paths as fileer-icon-bw.svg, 1024 viewBox).
struct BrandMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 1024
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.move(to: p(672, 248)); path.addLine(to: p(256, 248)); path.addLine(to: p(256, 776)); path.addLine(to: p(672, 776))
        path.move(to: p(256, 512)); path.addLine(to: p(768, 512))
        path.move(to: p(656, 400)); path.addLine(to: p(768, 512)); path.addLine(to: p(656, 624))
        return path
    }
}

struct BrandTile: View {
    @Environment(\.palette) private var palette
    var size: CGFloat = 43
    var body: some View {
        BrandMark().stroke(palette.buttonInk, style: StrokeStyle(lineWidth: size * 0.66 * 0.086, lineCap: .round, lineJoin: .round))
            .frame(width: size * 0.66, height: size * 0.66)
            .frame(width: size, height: size)
            .background(palette.primaryFill, in: RoundedRectangle(cornerRadius: size * 0.256))
            .accessibilityHidden(true)
    }
}

/// Opening animation: the tile pops in and the name rises, then fades. Skipped with Reduce Motion.
struct Splash: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var done = false
    var body: some View {
        if !done && !reduceMotion {
            ZStack {
                palette.canvas.ignoresSafeArea()
                VStack(spacing: 18) {
                    BrandTile(size: 104).scaleEffect(shown ? 1 : 0.6).rotationEffect(.degrees(shown ? 0 : -8)).opacity(shown ? 1 : 0)
                    Text("fileER").font(Fonts.text(30, bold: true)).foregroundStyle(palette.emphasis).offset(y: shown ? 0 : 8).opacity(shown ? 1 : 0)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.65)) { shown = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { withAnimation(.easeOut(duration: 0.45)) { done = true } }
            }
        }
    }
}

/// What kind of device a peer is, from the optional `platform` field (`/v1/info`) or TXT key `os`.
enum DeviceKind {
    /// This device's platform: an iPhone, an iPad, or a Mac running the app.
    static var local: String {
        if ProcessInfo.processInfo.isMacCatalystApp || ProcessInfo.processInfo.isiOSAppOnMac { return "macos" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
    }
    /// Accepts current values and the raw Node.js names older desktop apps sent (darwin, win32).
    static func normalize(_ raw: String) -> String {
        switch raw.lowercased() {
        case "darwin", "mac", "macos": "macos"
        case "win32", "windows": "windows"
        case "ios", "ipados", "android", "linux", "?": raw.lowercased()
        default: raw.isEmpty ? "" : "linux"
        }
    }
    /// Where received files land, as the user finds them. Follows the same compile-time split as `AppModel.destination`.
    @MainActor static var receivedLocation: String {
        #if targetEnvironment(macCatalyst)
        return "Downloads › fileER"
        #else
        // The iPad build running on a Mac saves inside its app container, which has no Files app path.
        if ProcessInfo.processInfo.isiOSAppOnMac { return (AppModel.destination.path as NSString).abbreviatingWithTildeInPath }
        return "Files › On My \(local == "ipados" ? "iPad" : "iPhone") › fileER › Received"
        #endif
    }
    static func symbol(_ platform: String) -> String {
        switch platform {
        case "ios": "iphone"
        case "ipados": "ipad"
        case "android": "candybarphone"
        case "macos": "laptopcomputer"
        case "windows": "pc"
        case "linux": "desktopcomputer"
        default: "display"
        }
    }
    static func label(_ platform: String) -> String {
        switch platform {
        case "ios": "iPhone"
        case "ipados": "iPad"
        case "android": "Android"
        case "macos": "Mac"
        case "windows": "Windows PC"
        case "linux": "Linux computer"
        default: "Device"
        }
    }
}

/// Device-type badge: SF Symbol for the platform in a small outlined square.
struct DeviceKindIcon: View {
    @Environment(\.palette) private var palette
    let platform: String
    var size: CGFloat = 26
    var body: some View {
        Image(systemName: DeviceKind.symbol(platform))
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(palette.emphasis)
            .frame(width: size, height: size)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.line, lineWidth: 1))
            .accessibilityLabel(DeviceKind.label(platform))
    }
}
