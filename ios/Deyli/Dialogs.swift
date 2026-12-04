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

struct IncomingSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let transfer: Transfer
    let onAccepted: () -> Void
    @State private var code = ""
    @State private var error = ""
    @FocusState private var focused: Bool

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
                    Text("wants to send \(transfer.files.count) file\(transfer.files.count == 1 ? "" : "s") (\(formatBytes(transfer.totalBytes)))\(transfer.resume ? "; \(formatBytes(transfer.doneBytes)) already received and kept" : "").").font(Fonts.text(15)).foregroundStyle(palette.ink)
                    if let free = model.freeSpace(), free < transfer.totalBytes - transfer.doneBytes { Notice(text: "Not enough free space: \(formatBytes(free)) available.", danger: true) }
                    VStack(spacing: 0) {
                        ForEach(transfer.files.prefix(50), id: \.id) { file in
                            HStack { Text(file.path).font(Fonts.text(12)).foregroundStyle(palette.ink).lineLimit(2); Spacer(); Text(formatBytes(file.size)).font(Fonts.mono(10)).foregroundStyle(palette.muted) }.padding(.vertical, 6)
                            Divider().overlay(palette.line)
                        }
                        if transfer.files.count > 50 { Hint(text: "…and \(transfer.files.count - 50) more").padding(.top, 6) }
                    }
                    FieldLabel(text: "Type the 4-digit code shown on \(transfer.peer.name)")
                    TextField("", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).focused($focused)
                        .font(Fonts.mono(32, bold: true)).tracking(12).multilineTextAlignment(.center).frame(maxWidth: 220).field(palette)
                        .onChange(of: code) { _, value in let digits = String(value.filter(\.isNumber).prefix(4)); if digits != value { code = digits }; error = "" }
                        .accessibilityLabel("Code")
                    Hint(text: "The code proves you are connected to that device and nobody is in between. A wrong code stops the share. Nothing is saved until you accept.")
                    if !error.isEmpty { Notice(text: error, danger: true) }
                    HStack(spacing: 10) {
                        Button("Decline") { model.decline(transfer); dismiss() }.themedButton(.danger)
                        Button("Accept ↓") {
                            do { try model.accept(transfer, code: code); model.notify("Accepted. Receiving…"); dismiss(); onAccepted() }
                            catch let failure { error = failure.localizedDescription }
                        }.themedButton(.primary).disabled(code.count != 4 || transfer.state != "awaiting-user")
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
