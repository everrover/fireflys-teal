import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case devices, transfers, history, settings
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String { switch self { case .devices: "laptopcomputer.and.iphone"; case .transfers: "arrow.up.arrow.down"; case .history: "clock.arrow.circlepath"; case .settings: "gearshape" } }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("deyli-theme") private var theme = "dark"
    @AppStorage("deyli-accent") private var accent = "auto"
    @State private var screen: Screen = .devices
    @State private var sendTo: Device?
    @State private var textTo: Device?
    @State private var dismissed: Set<String> = []

    var body: some View {
        let palette = Palette.make(dark: theme != "light", accent: accent)
        GeometryReader { geo in
            let wide = geo.size.width >= 700
            ZStack {
                palette.canvas.ignoresSafeArea()
                if wide {
                    HStack(spacing: 0) { Sidebar(screen: $screen); content(wide: true) }
                } else {
                    VStack(spacing: 0) { content(wide: false); BottomBar(screen: $screen) }
                }
                if !model.toast.isEmpty { ToastView(text: model.toast).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, wide ? 24 : 80) }
                Splash()
            }
        }
        .environment(\.palette, palette)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .tint(palette.emphasis)
        .sheet(item: $sendTo) { device in SendSheet(device: device, onDone: { sendTo = nil; screen = .transfers }).environment(\.palette, palette).environmentObject(model) }
        .sheet(item: $textTo) { device in TextSheet(device: device, onDone: { textTo = nil; screen = .transfers }).environment(\.palette, palette).environmentObject(model) }
        .sheet(item: Binding(get: { model.transfers.first { $0.direction == "in" && $0.state == "awaiting-user" && !dismissed.contains($0.id) && sendTo == nil && textTo == nil } }, set: { value in if value == nil, let open = model.transfers.first(where: { $0.direction == "in" && $0.state == "awaiting-user" && !dismissed.contains($0.id) }) { dismissed.insert(open.id) } })) { transfer in
            IncomingSheet(transfer: transfer, onAccepted: { screen = .transfers }).environment(\.palette, palette).environmentObject(model)
        }
    }

    @ViewBuilder private func content(wide: Bool) -> some View {
        VStack(spacing: 0) {
            TopBar(screen: screen, compact: !wide)
            if let identity = model.identity, !model.localNetworkExplained {
                LocalNetworkIntro(name: identity.name)
            } else if !model.startupError.isEmpty {
                ScrollView { Notice(text: "fileER could not start: \(model.startupError)", danger: true).padding(20) }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if ["error", "waiting", "reconnecting"].contains(model.status.peer) {
                            Notice(text: model.status.error, danger: model.status.peer != "reconnecting", action: ("Retry ↻", { model.retryNetworking() }))
                        }
                        switch screen {
                        case .devices: DevicesView(onSend: { sendTo = $0 }, onText: { textTo = $0 })
                        case .transfers: TransfersView(onReview: { dismissed.remove($0) })
                        case .history: HistoryView()
                        case .settings: SettingsView()
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 22)
                    .frame(maxWidth: screen == .settings ? 900 : 1100, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .pullToRefresh(enabled: screen == .devices) { await model.rescan() }
            }
        }
    }
}

struct Sidebar: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    @Binding var screen: Screen
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 11) { BrandTile(); Text("fileER").font(Fonts.text(24, bold: true)).tracking(-0.8).foregroundStyle(palette.sidebarInk) }.padding(.bottom, 16)
            ThisDevice(ink: palette.sidebarInk, muted: palette.sidebarMuted, stacked: true).padding(.bottom, 26)
            Text("SHARE").font(Fonts.text(9)).tracking(1.6).foregroundStyle(palette.sidebarMuted).padding(.bottom, 12)
            ForEach([Screen.devices, .transfers, .history]) { item in navItem(item) }
            Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1).padding(.vertical, 14)
            navItem(.settings)
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(model.status.peer == "listening" ? Color(red: 0.24, green: 0.86, blue: 0.52) : palette.muted).frame(width: 7, height: 7)
                Text(model.status.peer == "listening" ? "RECEIVING · PORT \(model.port)" : model.status.peer.uppercased()).font(Fonts.mono(9)).foregroundStyle(palette.sidebarMuted)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 26)
        .frame(width: 210, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
        .background(palette.sidebar.ignoresSafeArea())
    }
    private func navItem(_ item: Screen) -> some View {
        let active = screen == item
        let count = item == .transfers ? model.transfers.filter(\.isLive).count : 0
        return Button { screen = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon).frame(width: 20)
                Text(item.title).font(Fonts.text(13, bold: true))
                Spacer()
                if count > 0 { Text("\(count)").font(Fonts.text(10)).foregroundStyle(.white).padding(.horizontal, 5).background(palette.buttonInk, in: RoundedRectangle(cornerRadius: 3)) }
            }
            .foregroundStyle(active ? palette.buttonInk : palette.sidebarMuted)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(active ? palette.primaryFill : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct BottomBar: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    @Binding var screen: Screen
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Screen.allCases) { item in
                let active = screen == item
                Button { screen = item } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon).font(.system(size: 19))
                            if item == .transfers, model.transfers.contains(where: \.isLive) { Circle().fill(palette.emphasis).frame(width: 8, height: 8).offset(x: 6, y: -2) }
                        }
                        Text(item.title).font(Fonts.text(11, bold: true))
                    }
                    .foregroundStyle(active ? palette.emphasis : palette.sidebarMuted)
                    .frame(maxWidth: .infinity, minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.top, 6)
        .background(palette.sidebar.ignoresSafeArea(edges: .bottom))
    }
}

struct TopBar: View {
    @Environment(\.palette) private var palette
    let screen: Screen
    /// Phone layout: no sidebar, so the top bar carries the logo and this device.
    var compact = true
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if compact {
                    BrandTile(size: 34)
                    Text("fileER").font(Fonts.text(22, bold: true)).tracking(-0.6).foregroundStyle(palette.ink)
                }
                Spacer()
                Text(screen.title.uppercased()).font(Fonts.text(10, bold: true)).tracking(1.1).foregroundStyle(palette.emphasis)
            }
            if compact { ThisDevice(ink: palette.ink, muted: palette.muted) }
        }
        .padding(.horizontal, 20).padding(.vertical, 12).frame(minHeight: 60)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
    }

    /// First IPv4 address on Wi-Fi/hotspot/ethernet, for typing on another device.
    static func localAddress() -> String? {
        var result: String?, pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(item.pointee.ifa_flags), name = String(cString: item.pointee.ifa_name)
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            result = String(cString: host); if name == "en0" { break }
        }
        return result
    }
}

/// This device: type icon, emoji, name and the address others can type.
struct ThisDevice: View {
    @EnvironmentObject private var model: AppModel
    var ink: Color
    var muted: Color
    /// Sidebar: put the address on its own line under the name.
    var stacked = false
    static func address(port: UInt16) -> String { "\(TopBar.localAddress() ?? "no network")\(port > 0 ? ":\(port)" : "")" }
    var body: some View {
        if let identity = model.identity {
            let address = ThisDevice.address(port: model.port)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    DeviceKindIcon(platform: DeviceKind.local, size: 30)
                    Text(identity.emoji).font(.system(size: 22)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(identity.name).font(Fonts.text(14, bold: true)).foregroundStyle(ink).lineLimit(1)
                        Text(stacked ? "This \(DeviceKind.label(DeviceKind.local))" : "This \(DeviceKind.label(DeviceKind.local)) · \(address)")
                            .font(Fonts.mono(10)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.8).textSelection(.enabled)
                    }
                }
                // In the narrow sidebar the address gets its own line, so it is never cut off.
                if stacked { Text(address).font(Fonts.mono(12, bold: true)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled) }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct ToastView: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(palette.emphasis).frame(width: 4)
            Text(text).font(Fonts.text(13)).foregroundStyle(palette.ink).padding(.horizontal, 16).padding(.vertical, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.paper, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: palette.shadow, radius: 12, y: 4)
        .padding(.horizontal, 20)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Shown once, before iOS asks for Local Network permission, so the prompt makes sense.
struct LocalNetworkIntro: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    let name: String
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BrandTile(size: 64)
                Heading(title: "Hello, \(name)", description: "fileER sends files straight between your devices on the same Wi-Fi or hotspot. No internet, cloud or account.")
                Notice(text: "Next, iOS will ask to let fileER find and connect to devices on your local network. Allow it, or other devices cannot see or send to this one. You can change it later in iOS Settings › Privacy & Security › Local Network.")
                Hint(text: "Every share is confirmed on both devices with a 4-digit code. Received files appear in the Files app under On My iPhone › fileER › Received.")
                Button("Continue") { model.confirmLocalNetwork() }.themedButton(.primary)
            }.padding(24).frame(maxWidth: 560, alignment: .leading)
        }
    }
}

extension View {
    /// Pull to refresh only where it means something (the Devices screen), so other screens do not show a spinner.
    @ViewBuilder func pullToRefresh(enabled: Bool, _ action: @escaping @Sendable () async -> Void) -> some View {
        if enabled { refreshable(action: action) } else { self }
    }
}
