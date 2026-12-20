import SwiftUI

/// Numbered accordion, one section open at a time (hidden sections keep their unsaved input).
/// 00 Display applies immediately; other sections use the sticky Save bar.
struct SettingsView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    @AppStorage("deyli-theme") private var theme = "dark"
    @AppStorage("deyli-accent") private var accent = "auto"
    @State private var open: String? = "00"
    @State private var name = ""
    @State private var emoji = ""
    @State private var port = ""
    @State private var discovery = true
    @State private var codeTimeout = DeyliProtocol.defaultCodeTimeout
    @State private var loaded = false
    @State private var error = ""
    @State private var forget: PairedDevice?

    private var dirty: Bool { loaded && (name != model.identity?.name || emoji != model.identity?.emoji || port != "\(model.preferredPort)" || discovery != model.discoveryOn || codeTimeout != model.codeTimeout) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading(title: "Settings")
            panel("00", "Display", "MODE + ACCENT") { display }
            panel("01", "Identity", "NAME + KEY") { identitySection }
            panel("02", "Paired devices", "\(model.paired.count) PINNED") { pairedSection }
            panel("03", "Verification", "CODE CHECK") {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Comparison code (default): the receiver types the 4 digits shown by the sender", systemImage: "largecircle.fill.circle").font(Fonts.text(13)).foregroundStyle(palette.ink)
                    Label("QR code: not available yet", systemImage: "circle").font(Fonts.text(13)).foregroundStyle(palette.muted)
                    FieldLabel(text: "Code expires after")
                    Picker("Code expires after", selection: $codeTimeout) {
                        ForEach(DeyliProtocol.codeTimeouts, id: \.self) { minutes in Text(minutes == 0 ? "No timer" : "\(minutes) min").tag(minutes) }
                    }.pickerStyle(.segmented)
                    Hint(text: "Applies to shares you receive: if the code is not entered in time, the share stops and the sender has to send again. With no timer it waits until you accept or decline.")
                    Hint(text: "Every share is confirmed on both devices, resumes included; there is no auto-accept. A wrong code stops the share, warns both people and blocks retries from that device for 10 minutes after 3 failures.")
                }
            }
            panel("04", "Receiving and staging", "FILES APP") {
                VStack(alignment: .leading, spacing: 10) {
                    FieldLabel(text: "Received files")
                    Text(DeviceKind.receivedLocation).font(Fonts.mono(12)).foregroundStyle(palette.ink)
                    Hint(text: "Partial files stay in a private app folder that is excluded from backup and not purged by iOS. They move into Received only after every chunk is verified. Existing files are never overwritten. Abandoned partials are deleted after 7 days. Files are not opened automatically and are not encrypted at rest by fileER.")
                    Hint(text: "Free space: \(formatBytes(model.freeSpace()))")
                }
            }
            panel("05", "Browser guests", "OFF") {
                Notice(text: "Browser guests are not available yet. When added, they stay off by default and use a one-time PIN, an expiring session and access only to files you choose. Plain HTTP can be read and changed by others on the network, so use them only on trusted networks.")
            }
            panel("06", "Network", "PORT \(model.port)") { networkSection }
            if !error.isEmpty { Notice(text: error, danger: true) }
            saveBar
        }
        .onAppear { if !loaded { reset(); loaded = true } }
        .confirmationDialog("Forget \(forget?.name ?? "")? The next share needs a new code check.", isPresented: Binding(get: { forget != nil }, set: { if !$0 { forget = nil } }), titleVisibility: .visible) {
            Button("Forget", role: .destructive) { if let forget { model.forget(forget.id) }; forget = nil }
        }
    }

    private func reset() { name = model.identity?.name ?? ""; emoji = model.identity?.emoji ?? ""; port = "\(model.preferredPort)"; discovery = model.discoveryOn; codeTimeout = model.codeTimeout; error = "" }

    private func save() {
        do {
            if name != model.identity?.name || emoji != model.identity?.emoji { try model.updateIdentity(name: name, emoji: emoji) }
            if port != "\(model.preferredPort)" || discovery != model.discoveryOn { try model.updateNetwork(discovery: discovery, port: Int(port) ?? -1) }
            model.updateCodeTimeout(codeTimeout)
            error = ""; model.notify("Settings saved.")
        } catch let failure { error = failure.localizedDescription }
    }

    private var saveBar: some View {
        HStack(spacing: 10) {
            Text(dirty ? "You have unsaved changes. Display changes apply immediately." : "Display changes apply immediately. Other changes take effect after saving.").font(Fonts.text(11)).foregroundStyle(palette.muted)
            Spacer(minLength: 0)
            Button("Discard") { reset() }.themedButton(small: true).disabled(!dirty)
            Button("Save ↗\u{FE0E}") { save() }.themedButton(.primary, small: true).disabled(!dirty)
        }
        .padding(14).background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.line, lineWidth: 1))
        .shadow(color: palette.shadow, radius: 8, y: 3)
    }

    private func panel<Content: View>(_ number: String, _ title: String, _ hint: String, @ViewBuilder content: () -> Content) -> some View {
        let isOpen = open == number
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open = isOpen ? nil : number } } label: {
                HStack(spacing: 12) {
                    Text(number).font(Fonts.mono(11)).foregroundStyle(palette.emphasis).frame(width: 28, height: 28).background(palette.surface, in: RoundedRectangle(cornerRadius: 4))
                    Text(title).font(Fonts.text(16, bold: true)).foregroundStyle(palette.emphasis)
                    Spacer(minLength: 8)
                    Text(hint).font(Fonts.text(11)).foregroundStyle(palette.muted).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.muted).rotationEffect(.degrees(isOpen ? 180 : 0))
                }.padding(.horizontal, 18).frame(minHeight: 60).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(palette.line).frame(height: 1)
                content().padding(18)
            }
            .frame(height: isOpen ? nil : 0, alignment: .top).clipped().opacity(isOpen ? 1 : 0).accessibilityHidden(!isOpen)
        }
        .card(palette, radius: 8)
    }

    private var display: some View {
        VStack(alignment: .leading, spacing: 16) {
            FieldLabel(text: "Mode")
            HStack(spacing: 0) {
                ForEach([("dark", "☾ Dark"), ("light", "☀ Light")], id: \.0) { value, label in
                    Button(label) { theme = value }
                        .font(Fonts.text(13, bold: true)).foregroundStyle(theme == value ? palette.buttonInk : palette.muted)
                        .padding(.horizontal, 18).frame(minHeight: 44).background(theme == value ? palette.primaryFill : .clear)
                        .accessibilityAddTraits(theme == value ? .isSelected : [])
                }
            }.overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.line, lineWidth: 1)).clipShape(RoundedRectangle(cornerRadius: 6))
            FieldLabel(text: "Accent colour")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(Accent.all) { item in
                    let variant = palette.isDark ? item.dark : item.light
                    Button { accent = item.id } label: {
                        HStack(spacing: 8) {
                            Circle().fill(item.id == "auto" ? AnyShapeStyle(LinearGradient(colors: [Color(red: 1, green: 0.48, blue: 0.17), Color(red: 0, green: 0.72, blue: 1)], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(hex(variant.fill))).frame(width: 18, height: 18)
                            Text(item.label).font(Fonts.text(12, bold: true)).foregroundStyle(item.id == "auto" ? palette.ink : hex(variant.emphasis))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).frame(minHeight: 44)
                        .background(palette.input, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(accent == item.id ? palette.emphasis : palette.line, lineWidth: accent == item.id ? 2 : 1))
                    }.buttonStyle(.plain).accessibilityAddTraits(accent == item.id ? .isSelected : [])
                }
            }
            Hint(text: "Applies to headings, buttons, the logo tile and highlights. Auto keeps neon orange in dark mode and blue in light mode. Saved on this device only; changes apply immediately.")
        }
    }

    private var identitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldLabel(text: "Device name")
            TextField("Device name", text: $name).field(palette)
            FieldLabel(text: "Emoji")
            HStack { TextField("🙂", text: $emoji).frame(width: 70).multilineTextAlignment(.center).field(palette); Button("New random name ↻") { let random = model.regenerateName(); name = random.0; emoji = random.1 }.themedButton(small: true) }
            FieldLabel(text: "Certificate fingerprint (SHA-256)")
            Text((model.identity?.fingerprint ?? "").chunked(4)).font(Fonts.mono(11)).foregroundStyle(palette.ink).textSelection(.enabled)
                .padding(11).frame(maxWidth: .infinity, alignment: .leading).background(palette.surface, in: RoundedRectangle(cornerRadius: 4))
            Hint(text: "This device’s key stays in its keychain. Names are labels others see; the key and the code check identify a device. The app keeps its name until you change it.")
        }
    }

    private var pairedSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.paired.isEmpty { Hint(text: "No paired devices yet. A device is paired after its first share that passed the code check. Its key is then pinned: if it comes back with a different key, it is blocked.") }
            ForEach(Array(model.paired.values).sorted { $0.name < $1.name }) { device in
                HStack(spacing: 12) {
                    Text(device.emoji).font(.system(size: 26))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name).font(Fonts.text(14, bold: true)).foregroundStyle(palette.emphasis)
                        Text("Key \(DeyliProtocol.shortFingerprint(device.fingerprint))… · \(device.pairedAt.formatted(date: .abbreviated, time: .omitted))").font(Fonts.mono(10)).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    Button("Forget") { forget = device }.themedButton(.danger, small: true)
                }.padding(.vertical, 8)
            }
        }
    }

    private var networkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldLabel(text: "Preferred receiving port (TLS)")
            TextField("53317", text: $port).keyboardType(.numberPad).field(palette).frame(maxWidth: 200)
            Hint(text: "If the port is taken, iOS picks a free one; nearby devices learn it through discovery. Now receiving on port \(model.port).")
            Toggle(isOn: $discovery) { Text("Announce and discover devices with Bonjour").font(Fonts.text(13)).foregroundStyle(palette.ink) }.tint(palette.primaryFill)
            FieldLabel(text: "This device")
            Text("\(TopBar.localAddress() ?? "No network"):\(model.port)").font(Fonts.mono(12)).foregroundStyle(palette.ink).textSelection(.enabled)
            Hint(text: "Status: \(model.status.peer)\(model.status.error.isEmpty ? "" : " · \(model.status.error)"). Discovery data is untrusted: it only suggests addresses. Protocol v\(DeyliProtocol.version), 8 MB chunks, up to 3 parallel streams.")
        }
    }

    private func hex(_ value: UInt32) -> Color { Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255) }
}

extension String {
    func chunked(_ size: Int) -> String { stride(from: 0, to: count, by: size).map { String(Array(self)[$0..<Swift.min($0 + size, count)]) }.joined(separator: " ") }
}
