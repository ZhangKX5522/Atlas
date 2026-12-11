// What did I keep from this stay? The place name, dates, writing and original photos answer together.
// Think of the page as a dated field note. The photograph belongs to the traveler.
// The reading surface is warm paper and the album gives the image the entire stage.
import SwiftUI
import UIKit

struct PhoneVisitDetail: View {
    let visit: Visit
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @State private var deleting = false
    @State private var selectedPhoto: VisitPhoto?
    @State private var failure: String?

    var body: some View {
        let current = library.visits.first { $0.id == visit.id }
        NavigationStack {
            Group {
                if let current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if let region = catalog.regionsByID[current.regionID] {
                                HStack(alignment: .center, spacing: 13) {
                                    RegionImprint(region: region).foregroundStyle(PhoneInk.accent).frame(width: 43, height: 39)
                                    Text(current.locationSummary).font(.subheadline.weight(.medium)).foregroundStyle(PhoneInk.muted)
                                }
                            } else {
                                Text(current.locationSummary).font(.subheadline).foregroundStyle(PhoneInk.muted)
                            }
                            Text(current.placeName).font(.system(.largeTitle, design: .serif, weight: .medium))
                                .accessibilityAddTraits(.isHeader).textSelection(.enabled)
                            HStack(alignment: .top, spacing: 16) {
                                date("到访", value: current.arrival)
                                if let departed = current.departure {
                                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(PhoneInk.muted).padding(.top, 4)
                                        .accessibilityHidden(true)
                                    date("离开", value: departed)
                                }
                            }.fixedSize(horizontal: false, vertical: true)
                            Button { state.locate(current) } label: {
                                Label("在地图查看", systemImage: "map").frame(minHeight: 30)
                            }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                                .accessibilityIdentifier("phone.visit.locate")
                            ForEach(library.journeys.filter { current.journeyIDs.contains($0.id) }) { journey in
                                Divider()
                                Button { state.openJourney(journey) } label: {
                                    HStack(spacing: 11) {
                                        Image(systemName: "book.closed").foregroundStyle(PhoneInk.accent)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("所属旅行").font(.caption).foregroundStyle(PhoneInk.muted)
                                            Text(journey.name).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(PhoneInk.muted)
                                    }.frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("phone.visit.journey")
                            }
                            if !current.notes.isEmpty {
                                Divider()
                                Text(current.notes).lineSpacing(4).textSelection(.enabled)
                            }
                            if !current.tags.isEmpty {
                                Text(current.tags.map { "#" + $0 }.joined(separator: "   "))
                                    .font(.subheadline).foregroundStyle(PhoneInk.accent).textSelection(.enabled)
                                    .accessibilityLabel("标签，" + current.tags.joined(separator: "、"))
                            }
                            if !current.photos.isEmpty {
                                Divider()
                                Text("旅行相册").font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 7)], spacing: 7) {
                                    ForEach(current.photos) { photo in
                                        Button { selectedPhoto = photo } label: {
                                            Color.clear.aspectRatio(1.18, contentMode: .fit)
                                                .overlay { PhonePhotoView(photo: photo, library: library, gallery: false) }
                                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                        }.buttonStyle(.plain).accessibilityLabel("查看照片，" + photo.filename)
                                    }
                                }
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 6) {
                                Text(JournalDates.coordinate(current)).font(.system(.footnote, design: .monospaced))
                                    .accessibilityLabel("纬度 \(current.latitude)，经度 \(current.longitude)")
                                Text("创建于 " + AtlasDates.timestamp(current.createdAt) + "，修改于 " + AtlasDates.timestamp(current.updatedAt))
                                    .font(.footnote).monospacedDigit()
                            }.foregroundStyle(PhoneInk.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button { state.edit(current) } label: { Label("编辑记录", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = true } label: { Label("删除这次到访", systemImage: "trash") }
                            } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("到访操作")
                                .accessibilityIdentifier("phone.visit.actions")
                        }
                    }
                    .alert("删除「" + current.placeName + "」的这次到访？", isPresented: $deleting) {
                        Button("取消", role: .cancel) {}
                        Button("删除这次到访", role: .destructive) {
                            do { try library.deleteVisit(current.id); state.sheet = nil }
                            catch { failure = error.localizedDescription }
                        }
                    } message: {
                        Text(current.journeyIDs.count > 1
                             ? "此记录将从全部 \(current.journeyIDs.count) 本手记中删除，仅由它引用的照片也会移除。"
                             : "仅这条记录和只有它引用的照片会被删除。同一地点的其他到访会保留。")
                    }
                    .fullScreenCover(item: $selectedPhoto) { photo in
                        PhoneAlbum(photos: current.photos, initial: photo, library: library)
                    }
                } else {
                    ContentUnavailableView("找不到这次到访", systemImage: "book.closed", description: Text("记录可能已被删除。"))
                }
            }
            .background(PhoneInk.paper).foregroundStyle(PhoneInk.text)
            .navigationTitle("到访记录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { state.sheet = nil }.accessibilityIdentifier("phone.visit.done")
                }
            }
            .alert("无法删除记录", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") { failure = nil }
            } message: { Text(failure ?? "") }
        }
        .tint(PhoneInk.accent)
    }

    private func date(_ title: String, value: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(PhoneInk.muted)
            Text(AtlasDates.string(value)).font(.body.weight(.medium)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
}

private struct PhoneAlbum: View {
    let photos: [VisitPhoto]
    @State private var selected: String
    let library: TravelLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce

    init(photos: [VisitPhoto], initial: VisitPhoto, library: TravelLibrary) {
        self.photos = photos
        self.library = library
        _selected = State(initialValue: initial.id)
    }

    var body: some View {
        let position = photos.firstIndex { $0.id == selected } ?? 0
        ZStack {
            Color(red: 0.055, green: 0.065, blue: 0.07).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(photos.indices.contains(position) ? photos[position].filename : "")
                        .font(.headline).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Button("完成") { dismiss() }.font(.body.weight(.semibold)).frame(minHeight: 44)
                }.padding(.horizontal, 18)
                TabView(selection: $selected) {
                    ForEach(photos) { photo in
                        PhonePhotoView(photo: photo, library: library, gallery: true).tag(photo.id)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
                if photos.count > 1 {
                    HStack(spacing: 20) {
                        Button { choose(position - 1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                            .disabled(position == 0).accessibilityLabel("上一张")
                        Text("\(position + 1) / \(photos.count)").font(.subheadline).monospacedDigit()
                            .accessibilityLabel("第 \(position + 1) 张，共 \(photos.count) 张")
                        Button { choose(position + 1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                            .disabled(position >= photos.count - 1).accessibilityLabel("下一张")
                    }
                }
            }
        }.preferredColorScheme(.dark).foregroundStyle(.white).tint(.white)
    }

    private func choose(_ position: Int) {
        guard photos.indices.contains(position) else { return }
        withAnimation(reduce ? nil : .spring(duration: 0.3, bounce: 0)) { selected = photos[position].id }
    }
}

private struct PhonePhotoView: View {
    let photo: VisitPhoto
    let library: TravelLibrary
    let gallery: Bool
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                if gallery {
                    PhoneZoomImage(image: image, description: photo.filename)
                } else {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            } else if failed {
                Label("图片无法读取", systemImage: "photo").font(.footnote)
                    .foregroundStyle(gallery ? .white : PhoneInk.muted)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("读取图片")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.id) {
            failed = false
            image = nil
            do {
                let cg = try await PhonePhotoReader.shared.thumbnail(of: photo, library: library,
                                                                    pixels: gallery ? 2600 : 320)
                guard !Task.isCancelled else { return }
                if let cg { image = UIImage(cgImage: cg) }
                else { failed = true }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

/// Bound the number of original BLOBs in flight even if an entire 24-photo grid appears at once.
private actor PhonePhotoReader {
    static let shared = PhonePhotoReader()
    private let thumbnails = NSCache<NSString, CGImage>()
    private var reading = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init() { thumbnails.totalCostLimit = 24 * 1024 * 1024 }

    func thumbnail(of photo: VisitPhoto, library: TravelLibrary, pixels: Int) async throws -> CGImage? {
        let key = "\(photo.id)-\(pixels)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        if reading {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            reading = true
        }
        defer {
            if waiting.isEmpty { reading = false }
            else { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        if let cached = thumbnails.object(forKey: key) { return cached }
        let data = try await library.imageData(for: photo)
        try Task.checkCancellation()
        guard let cg = PhotoAsset.thumbnail(data, maxPixels: pixels) else { return nil }
        thumbnails.setObject(cg, forKey: key, cost: cg.bytesPerRow * cg.height)
        return cg
    }
}

private struct PhoneZoomImage: UIViewRepresentable {
    let image: UIImage
    let description: String

    func makeUIView(context: Context) -> PhotoScrollView { PhotoScrollView() }

    func updateUIView(_ view: PhotoScrollView, context: Context) {
        view.accessibilityLabel = description
        view.setPhoto(image)
    }

    final class PhotoScrollView: UIScrollView, UIScrollViewDelegate {
        private let picture = UIImageView()
        private var lastSize = CGSize.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            minimumZoomScale = 1; maximumZoomScale = 4
            showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            isAccessibilityElement = true; accessibilityTraits = [.image]
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "放大照片", target: self, selector: #selector(enlargePhoto)),
                UIAccessibilityCustomAction(name: "还原照片", target: self, selector: #selector(fitPhoto))
            ]
            addSubview(picture)
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        required init?(coder: NSCoder) { nil }

        func setPhoto(_ image: UIImage) {
            guard picture.image !== image else { return }
            picture.image = image
            lastSize = .zero
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let image = picture.image, bounds.width > 0, bounds.height > 0 else { return }
            if bounds.size != lastSize {
                lastSize = bounds.size
                setZoomScale(1, animated: false)
                let factor = min(bounds.width / image.size.width, bounds.height / image.size.height)
                picture.frame = CGRect(origin: .zero, size: CGSize(width: image.size.width * factor, height: image.size.height * factor))
                contentSize = picture.bounds.size
            }
            centerPhoto()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPhoto() }

        private func centerPhoto() {
            let dx = max(0, (bounds.width - contentSize.width) / 2)
            let dy = max(0, (bounds.height - contentSize.height) / 2)
            let inset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
            if contentInset != inset { contentInset = inset }
            panGestureRecognizer.isEnabled = zoomScale > minimumZoomScale + 0.01
        }

        @objc private func enlargePhoto() -> Bool {
            setZoomScale(2.5, animated: !UIAccessibility.isReduceMotionEnabled)
            return true
        }

        @objc private func fitPhoto() -> Bool {
            setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
            return true
        }

        @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
            let animated = !UIAccessibility.isReduceMotionEnabled
            if zoomScale > 1.01 { setZoomScale(1, animated: animated) }
            else {
                let point = tap.location(in: picture)
                let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
                zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                width: size.width, height: size.height), animated: animated)
            }
        }
    }
}
