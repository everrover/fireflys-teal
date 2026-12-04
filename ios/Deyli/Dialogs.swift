import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A photo or video copied out of the library into a temporary file, so it can be read in chunks.
struct PickedMedia: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in PickedMedia(url: try copy(received.file)) }
        FileRepresentation(importedContentType: .image) { received in PickedMedia(url: try copy(received.file)) }
    }
    static func copy(_ file: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Outgoing/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: target)
        return target
    }
}

struct SendSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let device: Device
    let onDone: () -> Void
    @State private var urls: [URL] = []
    @State private var importing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var loadingPhotos = false
    @State private var error = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) { Text(device.emoji).font(.system(size: 36)); VStack(alignment: .leading) { Text(device.name).font(Fonts.text(18, bold: true)).foregroundStyle(palette.ink); Text(device.address).font(Fonts.mono(11)).foregroundStyle(palette.muted) } }
                    HStack(spacing: 8) {
                        Button { importing = true } label: { Label("Files or folders", systemImage: "folder") }.themedButton()
                        PhotosPicker(selection: $photos, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) { Label("Photos", systemImage: "photo.on.rectangle") }.themedButton()
                    }
                    if loadingPhotos { HStack { ProgressView(); Hint(text: "Preparing photos…") } }
                    if urls.isEmpty { Hint(text: "Choose what to send. Folders keep their structure. Files must not change while sending.") }
                    VStack(spacing: 0) {
                        ForEach(urls, id: \.self) { url in
                            HStack {
                                Image(systemName: url.hasDirectoryPath ? "folder" : "doc").foregroundStyle(palette.muted)
                                Text(url.lastPathComponent).font(Fonts.text(13)).foregroundStyle(palette.ink).lineLimit(1)
                                Spacer()
                                Button { urls.removeAll { $0 == url } } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Remove \(url.lastPathComponent)")
                            }.padding(.horizontal, 12).padding(.vertical, 4)
                            Divider().overlay(palette.line)
                        }
                    }.card(palette).opacity(urls.isEmpty ? 0 : 1)
                    if !error.isEmpty { Notice(text: error, danger: true) }
                }.padding(20)
            }
            .background(palette.paper)
            .navigationTitle("Send files").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send ↗\u{FE0E}") {
                        busy = true
                        Task {
                            do { try await model.send(to: device, urls: urls); model.notify("Offer sent. Read the code to the receiver."); dismiss(); onDone() }
                            catch let failure { error = failure.localizedDescription }
                            busy = false
                        }
                    }.disabled(urls.isEmpty || busy || loadingPhotos).bold()
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
                switch result { case .success(let picked): urls.append(contentsOf: picked.filter { !urls.contains($0) }); case .failure(let failure): error = failure.localizedDescription }
            }
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                loadingPhotos = true
                Task {
                    for item in items { if let media = try? await item.loadTransferable(type: PickedMedia.self) { urls.append(media.url) } }
                    photos = []; loadingPhotos = false
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Send a text message: same code check as files; the receiver sees the text only after accepting.
struct TextSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let device: Device
    let onDone: () -> Void
    @State private var text = ""
    @State private var error = ""
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FieldLabel(text: "Text, a link, a password…")
                    TextEditor(text: $text).focused($focused).font(Fonts.text(15)).foregroundStyle(palette.ink).scrollContentBackground(.hidden)
                        .frame(minHeight: 180).padding(8).background(palette.surface, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.line, lineWidth: 1))
                        .onChange(of: text) { _, _ in error = "" }.accessibilityLabel("Message")
                    HStack { Hint(text: "Goes straight to \(device.name), encrypted, after the same 4-digit code check as files. Nothing is saved as a file."); Spacer(); Text("\(text.utf16.count) / 65,536").font(Fonts.mono(10)).foregroundStyle(palette.muted) }
                    if !error.isEmpty { Notice(text: error, danger: true) }
                }.padding(20)
            }
            .background(palette.paper)
            .navigationTitle("Message to \(device.name)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send ↗\u{FE0E}") {
                        do { try model.sendText(to: device, text: text); model.notify("Message offered. Read the code to the receiver."); dismiss(); onDone() }
                        catch let failure { error = failure.localizedDescription }
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).bold()
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

struct IncomingSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let transfer: Transfer
    let onAccepted: () -> Void
    @State private var code = ""
    @State private var error = ""
    @State private var scanning = false
    @FocusState private var focused: Bool

    private func accept(scanned: String? = nil) {
        do { try model.accept(transfer, code: code, scanned: scanned); model.notify(transfer.kind == "text" ? "Message received." : "Accepted. Receiving…"); dismiss(); onAccepted() }
        catch let failure { scanning = false; error = failure.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Text(transfer.peer.emoji).font(.system(size: 42)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(transfer.peer.name).font(Fonts.text(19, bold: true)).foregroundStyle(palette.ink)
                            Text("\(transfer.peer.address) · key \(DeyliProtocol.shortFingerprint(transfer.peer.fingerprint))… · \(model.paired[transfer.peer.id] != nil ? "paired before" : "new device")").font(Fonts.mono(10)).foregroundStyle(palette.muted)
                        }
                    }
                    if transfer.kind == "text" {
                        Text("wants to send you a message (\(transfer.text.utf16.count) character\(transfer.text.utf16.count == 1 ? "" : "s")). It is shown after you accept.").font(Fonts.text(15)).foregroundStyle(palette.ink)
                    } else {
                    Text("wants to send \(transfer.files.count) file\(transfer.files.count == 1 ? "" : "s") (\(formatBytes(transfer.totalBytes)))\(transfer.resume ? "; \(formatBytes(transfer.doneBytes)) already received and kept" : "").").font(Fonts.text(15)).foregroundStyle(palette.ink)
                    if let free = model.freeSpace(), free < transfer.totalBytes - transfer.doneBytes { Notice(text: "Not enough free space: \(formatBytes(free)) available.", danger: true) }
                    VStack(spacing: 0) {
                        ForEach(transfer.files.prefix(50), id: \.id) { file in
                            HStack { Text(file.path).font(Fonts.text(12)).foregroundStyle(palette.ink).lineLimit(2); Spacer(); Text(formatBytes(file.size)).font(Fonts.mono(10)).foregroundStyle(palette.muted) }.padding(.vertical, 6)
                            Divider().overlay(palette.line)
                        }
                        if transfer.files.count > 50 { Hint(text: "…and \(transfer.files.count - 50) more").padding(.top, 6) }
                    }
                    }
                    FieldLabel(text: "Type the 4-digit code shown on \(transfer.peer.name)")
                    TextField("", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).focused($focused)
                        .font(Fonts.mono(32, bold: true)).tracking(12).multilineTextAlignment(.center).frame(maxWidth: 220).field(palette)
                        .onChange(of: code) { _, value in let digits = String(value.filter(\.isNumber).prefix(4)); if digits != value { code = digits }; error = "" }
                        .accessibilityLabel("Code")
                    Button(scanning ? "Close camera" : "Scan QR code instead ⌗") { error = ""; scanning.toggle(); focused = !scanning }.themedButton(small: true)
                    if scanning {
                        QRScannerView(onResult: { accept(scanned: $0) }, onError: { error = $0; scanning = false })
                            .frame(height: 280).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    Hint(text: "The code proves you are connected to that device and nobody is in between. Scanning the QR code on the sender checks the same thing with a much longer number. A wrong code stops the share. Nothing is saved until you accept.")
                    if !error.isEmpty { Notice(text: error, danger: true) }
                    HStack(spacing: 10) {
                        Button("Decline") { model.decline(transfer); dismiss() }.themedButton(.danger)
                        Button("Accept ↓") { accept() }.themedButton(.primary).disabled(code.count != 4 || transfer.state != "awaiting-user")
                    }
                }.padding(20)
            }
            .background(palette.paper)
            .navigationTitle(transfer.resume ? "Resume a share?" : "Incoming share").navigationBarTitleDisplayMode(.inline)
            .onAppear { focused = true }
        }
        .interactiveDismissDisabled(false)
    }
}
