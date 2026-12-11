// Question — Which photographs do I want to keep with this entry?
// Metaphor — A strip of contact prints, attached to the original page.
// Temperature — The photographs supply their own color; the surrounding paper stays quiet.
// Stage — The strip lives in the visit's appendix, and the system photo picker remains private.
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private struct OriginalPhoto: Transferable {
    let prepared: PreparedPhoto

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            let url = file.file
            let prepared = try await Task.detached(priority: .utility) { try PhotoAsset.prepare(url) }.value
            return OriginalPhoto(prepared: prepared)
        }
    }
}

struct PhoneVisitPhotos: View {
    let library: TravelLibrary
    @Binding var photos: [VisitPhoto]
    @Binding var pending: [PreparedPhoto]
    @Binding var importing: Bool
    let report: (String) -> Void
    @State private var items: [PhotosPickerItem] = []
    @State private var completed = 0

    var body: some View {
        PhoneEditorField(title: "旅行照片") {
            if !photos.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(photos) { photo in thumbnail(photo) }
                    }
                }.scrollIndicators(.hidden)
            }
            if importing {
                HStack {
                    ProgressView()
                    Text("正在读取照片 \(min(completed + 1, items.count)) / \(items.count)")
                        .font(.subheadline.monospacedDigit())
                }.frame(minHeight: 44)
            } else if photos.count < PhotoAsset.maximumCount {
                PhotosPicker(selection: $items, maxSelectionCount: PhotoAsset.maximumCount - photos.count,
                             selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current) {
                    Label("添加照片", systemImage: "photo.badge.plus").frame(minHeight: 44)
                }.accessibilityIdentifier("visit.photos")
            } else {
                Text("已添加 \(PhotoAsset.maximumCount) 张照片").font(.footnote).foregroundStyle(PhoneInk.muted)
            }
        }
        .task(id: items) {
            guard !items.isEmpty else { return }
            importing = true
            completed = 0
            defer { importing = false }
            var failures: [String] = []
            for item in items {
                do {
                    try Task.checkCancellation()
                    guard let transferred = try await item.loadTransferable(type: OriginalPhoto.self) else {
                        throw LibraryError.message("未能读取所选照片。")
                    }
                    try Task.checkCancellation()
                    let original = transferred.prepared
                    if photos.count < PhotoAsset.maximumCount, !photos.contains(where: { $0.id == original.photo.id }) {
                        photos.append(original.photo)
                        pending.append(original)
                    }
                } catch {
                    if Task.isCancelled { return }
                    failures.append(error.localizedDescription)
                }
                completed += 1
            }
            items = []
            if let first = failures.first {
                report("\(failures.count) 张照片未能加入。\n" + first)
            }
        }
    }

    private func thumbnail(_ photo: VisitPhoto) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topTrailing) {
                PhonePhotoThumbnail(library: library, photo: photo,
                                   original: pending.first { $0.photo.id == photo.id }?.data)
                    .frame(width: 91, height: 78).clipped()
                Button {
                    photos.removeAll { $0.id == photo.id }
                    pending.removeAll { $0.photo.id == photo.id }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.72))
                        .frame(width: 44, height: 44, alignment: .topTrailing).padding(3)
                }
                .buttonStyle(.plain).accessibilityLabel("移除照片 " + photo.filename)
                    .accessibilityIdentifier("visit.photo.remove." + photo.id)
            }.clipShape(RoundedRectangle(cornerRadius: 7))
            Text(photo.filename).font(.caption2).lineLimit(1).frame(width: 91, alignment: .leading)
        }
    }
}

/// The pending file is still private to the draft, including after its appendix is collapsed.
private struct PhonePhotoThumbnail: View {
    let library: TravelLibrary
    let photo: VisitPhoto
    let original: Data?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Rectangle().fill(PhoneInk.surface).overlay { Image(systemName: "photo") } }
        }
        .accessibilityHidden(true)
        .task(id: photo.id) {
            if let original {
                let result = await Task.detached(priority: .utility) { PhotoAsset.thumbnail(original, maxPixels: 200) }.value
                guard !Task.isCancelled, let result else { return }
                image = UIImage(cgImage: result)
            } else { image = library.thumbnail(for: photo, maxPixels: 200) }
        }
    }
}
