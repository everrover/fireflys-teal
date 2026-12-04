import SwiftUI

struct DevicesView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    let onSend: (Device) -> Void
    let onText: (Device) -> Void
    @State private var address = ""
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Heading(title: "Devices", description: "fileER apps on this network appear here. Both people confirm every share with a 4-digit code.",
                    action: AnyView(Button(model.scanning ? "Scanning…" : "Re-scan ↻") { Task { await model.rescan() } }
                        .themedButton(small: true).disabled(model.scanning).accessibilityHint("Searches the network for fileER devices again")))
            if model.devices.isEmpty {
                EmptyState(symbol: "◎", title: "Looking for devices…", text: "Open fileER on another phone or computer on the same Wi-Fi or hotspot. If it does not appear, add it by address below.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 440), spacing: 14, alignment: .top)], spacing: 14) { ForEach(model.devices, id: \.key) { DeviceCard(device: $0, onSend: onSend, onText: onText) } }
            }
            SectionTitle(text: "Add by address")
            HStack(spacing: 8) {
                TextField("192.168.1.20:53317", text: $address).keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled().field(palette)
                Button("Add") { Task { busy = true; do { try await model.addManual(address); model.notify("Added \(address)."); address = "" } catch { model.notify(error.localizedDescription) }; busy = false } }
                    .themedButton().disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            .frame(maxWidth: 560)
            Hint(text: "The other device shows its address at the top of its screen.")
        }
    }
}

struct DeviceCard: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    let device: Device
    let onSend: (Device) -> Void
    let onText: (Device) -> Void
    var body: some View {
        let blocked = device.keyChanged || device.protocolMismatch
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(device.emoji).font(.system(size: 30)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name).font(Fonts.text(16, bold: true)).foregroundStyle(palette.ink).lineLimit(1)
                    // One line when it fits; otherwise the address moves to its own line instead of being cut off.
                    ViewThatFits(in: .horizontal) {
                        Text("\(DeviceKind.label(device.platform)) · \(device.address)").lineLimit(1).fixedSize()
                        VStack(alignment: .leading, spacing: 1) { Text(DeviceKind.label(device.platform)); Text(device.address).lineLimit(1).minimumScaleFactor(0.75) }
                    }
                    .font(Fonts.mono(11)).foregroundStyle(palette.muted).textSelection(.enabled)
                }
                Spacer(minLength: 8)
                DeviceKindIcon(platform: device.platform, size: 36)
            }
            HStack(spacing: 5) {
                Tag(text: device.online ? "● Online" : "○ Offline", tone: device.online ? .ok : .dark)
                Tag(text: device.source == "manual" ? "Manual" : "Nearby", tone: .dark)
                if device.paired { Tag(text: "✓ Paired", tone: .accent) }
                if device.keyChanged { Tag(text: "Key changed", tone: .danger) }
            }
            if !device.fingerprint.isEmpty { Hint(text: "Key \(DeyliProtocol.shortFingerprint(device.fingerprint))…") }
            if !device.online, !device.error.isEmpty { Hint(text: device.error) }
            HStack {
                Button("Send files ↗\u{FE0E}") { onSend(device) }.themedButton(.primary, small: true).disabled(!device.online || blocked)
                Button("Text ✎\u{FE0E}") { onText(device) }.themedButton(small: true).disabled(!device.online || blocked).accessibilityLabel("Send text")
                if device.source == "manual" { Button("Remove") { model.removeManual(device.address) }.themedButton(.text, small: true) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .card(palette, border: blocked ? palette.dangerLine : nil)
        .opacity(device.online ? 1 : 0.6)
    }
}

struct TransfersView: View {
    @EnvironmentObject private var model: AppModel
    let onReview: (String) -> Void
    var body: some View {
        let _ = model.revision
        let active = model.transfers.filter { $0.isLive || $0.state == "interrupted" }, done = model.transfers.filter { !($0.isLive || $0.state == "interrupted") }
        VStack(alignment: .leading, spacing: 14) {
            Heading(title: "Transfers", description: "Files go straight between devices in 8 MB chunks, each checked by hash. Keep fileER open for very large transfers; a dropped connection can resume.")
            if model.transfers.isEmpty { EmptyState(symbol: "⇅", title: "Nothing moving", text: "Pick a device to send files. Incoming shares appear here and ask for your confirmation first.") }
            if !active.isEmpty { SectionTitle(text: "Active") }
            ForEach(active) { TransferCard(transfer: $0, onReview: onReview) }
            if !done.isEmpty { SectionTitle(text: "Finished this session") }
            ForEach(done) { TransferCard(transfer: $0, onReview: onReview) }
        }
    }
}

struct TransferCard: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    let transfer: Transfer
    let onReview: (String) -> Void
    @State private var showFiles = false
    var body: some View {
        let outgoing = transfer.direction == "out"
        let fraction = transfer.totalBytes > 0 ? Double(transfer.doneBytes) / Double(transfer.totalBytes) : (transfer.state == "completed" ? 1 : 0)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(transfer.peer.emoji).font(.system(size: 30)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(outgoing ? "To" : "From") \(transfer.peer.name.isEmpty ? transfer.peer.address : transfer.peer.name)").font(Fonts.text(16, bold: true)).foregroundStyle(palette.ink).lineLimit(1)
                    Text(transfer.kind == "text" ? "Message · \(transfer.text.utf16.count) characters" : "\(transfer.files.count) file\(transfer.files.count == 1 ? "" : "s") · \(formatBytes(transfer.totalBytes))").font(Fonts.mono(11)).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 5) {
                Tag(text: outgoing ? "↑ Sending" : "↓ Receiving", tone: .dark)
                Tag(text: transfer.stalled ? "Waiting for sender" : stateLabels[transfer.state] ?? transfer.state, tone: stateTone(transfer.state))
                if transfer.resume && transfer.isLive { Tag(text: "Resume", tone: .accent) }
            }
            if transfer.state == "awaiting-receiver", !transfer.code.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(transfer.code).font(Fonts.mono(40, bold: true)).tracking(10).foregroundStyle(palette.emphasis).accessibilityLabel("Code \(transfer.code.map(String.init).joined(separator: " "))")
                    if !transfer.qr.isEmpty { QRCodeImage(text: transfer.qr) }
                    Text("Tell the receiver this code\(transfer.qr.isEmpty ? "" : ", or let them scan the QR code with fileER"). If their screen asks for a different number, stop: someone may be in between.").font(Fonts.text(13)).foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.highlight, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.highlightLine, lineWidth: 1))
            }
            if transfer.state == "awaiting-user" { Button("Review and enter code") { onReview(transfer.id) }.themedButton(.primary, small: true) }
            if transfer.kind == "text", transfer.direction == "out" || transfer.state == "completed" {
                VStack(alignment: .leading, spacing: 10) {
                    Text(transfer.text).font(Fonts.text(14)).foregroundStyle(palette.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).lineLimit(30)
                    Button("Copy ⧉\u{FE0E}") { copyToClipboard(transfer.text, model) }.themedButton(small: true)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.line, lineWidth: 1))
            }
            if transfer.kind != "text", ["sending", "accepted", "interrupted", "partial"].contains(transfer.state) || transfer.doneBytes > 0 {
                ProgressBar(value: fraction)
                HStack {
                    Text("\(formatBytes(transfer.doneBytes)) of \(formatBytes(transfer.totalBytes)) · \(Int(fraction * 100))%")
                    Spacer()
                    if transfer.isLive, transfer.speed > 0 { Text("\(formatBytes(Int64(transfer.speed)))/s · \(formatDuration(Double(transfer.totalBytes - transfer.doneBytes) / transfer.speed)) left") }
                }.font(Fonts.mono(10)).foregroundStyle(palette.muted)
            }
            if !transfer.error.isEmpty { Notice(text: transfer.error, danger: transfer.state != "completed") }
            if transfer.state == "interrupted" { Hint(text: "Received chunks are kept. Resume sends only what is missing; both people confirm again with a new code.") }
            if transfer.kind != "text" { DisclosureGroup(isExpanded: $showFiles) {
                VStack(spacing: 0) {
                    ForEach(transfer.files.prefix(200), id: \.id) { file in
                        HStack(alignment: .top) {
                            Text(file.path).font(Fonts.text(12)).foregroundStyle(palette.ink)
                            Spacer()
                            Text(file.state == "error" ? file.error : file.state == "done" ? "✓ \(formatBytes(file.size))" : formatBytes(file.size)).font(Fonts.mono(10)).foregroundStyle(file.state == "error" ? palette.danger : palette.muted).multilineTextAlignment(.trailing)
                        }.padding(.vertical, 6)
                        Divider().overlay(palette.line)
                    }
                }
            } label: { FieldLabel(text: "Files") } }
            HStack(spacing: 8) {
                if outgoing && transfer.state == "interrupted" && transfer.kind != "text" { Button("Resume ↻") { model.resume(transfer) }.themedButton(.primary, small: true) }
                if outgoing && (transfer.state == "failed" || (transfer.kind == "text" && transfer.state == "interrupted")) { Button(transfer.kind == "text" ? "Send again" : "Try again") { model.resume(transfer) }.themedButton(small: true) }
                if transfer.isLive || transfer.state == "interrupted" { Button(["awaiting-user", "verifying"].contains(transfer.state) ? "Decline" : "Cancel") { model.cancel(transfer) }.themedButton(.danger, small: true) }
                if !outgoing && transfer.state == "completed" && transfer.kind != "text" { Text("Saved in \(DeviceKind.receivedLocation)").font(Fonts.text(12)).foregroundStyle(palette.muted) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .card(palette, border: transfer.state == "failed" ? palette.dangerLine : nil)
    }
}

struct HistoryView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var model: AppModel
    @State private var confirmClear = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Heading(title: "History", description: "Finished, declined and failed shares on this device. File contents are not kept here; messages are, on this device only, until you clear the history.")
                if !model.history.isEmpty { Button("Clear") { confirmClear = true }.themedButton(small: true) }
            }
            if model.history.isEmpty { EmptyState(symbol: "◷", title: "No history yet", text: "Shares you send or receive will be listed here.") }
            VStack(spacing: 0) {
                ForEach(model.history) { entry in
                    HStack(alignment: .top, spacing: 12) {
                        Text(entry.peerEmoji).font(.system(size: 24)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(entry.direction == "out" ? "↑ To" : "↓ From") \(entry.peerName)").font(Fonts.text(14, bold: true)).foregroundStyle(palette.ink)
                            if entry.kind == "text" {
                                Text("Message · \(entry.at.formatted(date: .abbreviated, time: .shortened))").font(Fonts.mono(10)).foregroundStyle(palette.muted)
                                if let text = entry.text {
                                    Text(text).font(Fonts.text(12)).foregroundStyle(palette.ink).lineLimit(4).textSelection(.enabled)
                                    Button("Copy") { copyToClipboard(text, model) }.themedButton(.text, small: true)
                                }
                            } else {
                            Text("\(entry.files) file\(entry.files == 1 ? "" : "s") · \(formatBytes(entry.bytes)) · \(entry.at.formatted(date: .abbreviated, time: .shortened))").font(Fonts.mono(10)).foregroundStyle(palette.muted)
                            Text(entry.names.joined(separator: ", ")).font(Fonts.text(11)).foregroundStyle(palette.muted).lineLimit(2)
                            }
                            if !entry.error.isEmpty { Text(entry.error).font(Fonts.text(11)).foregroundStyle(palette.muted) }
                        }
                        Spacer(minLength: 0)
                        Tag(text: stateLabels[entry.state] ?? entry.state, tone: stateTone(entry.state))
                    }.padding(14)
                    if entry.id != model.history.last?.id { Divider().overlay(palette.line) }
                }
            }.card(palette).opacity(model.history.isEmpty ? 0 : 1)
        }
        .confirmationDialog("Clear the share history on this device?", isPresented: $confirmClear, titleVisibility: .visible) { Button("Clear history", role: .destructive) { model.clearHistory() } }
    }
}
