// Question: What do I remember about this one stay?
// Metaphor: a field-note page with its date, position, photographs and original notes.
// Temperature: intimate and calm; removal gets an explicit, reversible confirmation.
// Stage: the title and coordinates identify the place, and the user's own images open into a full viewing surface.
import SwiftUI

struct VisitDetail: View {
    let visit: Visit
    @ObservedObject var library: TravelLibrary
    let journey: Journey?
    @ObservedObject var state: AtlasState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion
    @State private var deleting = false
    @State private var viewingPhoto: VisitPhoto?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("到访记录", systemImage: "book.pages").font(.body.weight(.medium))
                    .foregroundStyle(Ink.accent)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(AtlasAction())
            }.padding(.horizontal, 22).padding(.vertical, 12)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(visit.placeName).font(.custom("Songti SC", size: 37, relativeTo: .largeTitle)).textSelection(.enabled)
                            .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(visit.locationSummary).font(.subheadline).foregroundStyle(Ink.muted)
                                Text(JournalDates.coordinate(visit)).font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(Ink.muted).monospacedDigit()
                                    .accessibilityLabel("纬度 \(visit.latitude)，经度 \(visit.longitude)")
                            }
                            Spacer()
                            Button {
                                dismiss()
                                state.showVisit(visit)
                            } label: {
                                Label("在地图查看", systemImage: "map").font(.caption.weight(.medium))
                                    .foregroundStyle(Ink.accent)
                            }.buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 14) {
                        dateBlock("到访日期", visit.arrival)
                        if let end = visit.departure {
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Ink.faint)
                                .accessibilityHidden(true)
                            dateBlock("离开日期", end)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Ink.sidebar.opacity(0.70), in: RoundedRectangle(cornerRadius: 11))
                    let memberships = (journey.map { [$0] } ?? []) + library.journeys.filter {
                        $0.id != journey?.id && visit.journeyIDs.contains($0.id)
                    }
                    ForEach(memberships) { journey in
                        HStack(spacing: 12) {
                            Text("所属旅行").font(.caption).foregroundStyle(Ink.muted)
                            Button {
                                dismiss()
                                state.navigate(.journeys)
                                state.openJourney = journey.id
                            } label: {
                                HStack(spacing: 5) {
                                    Text(journey.name).font(.body.weight(.medium))
                                    Image(systemName: "chevron.right").font(.caption2)
                                }.foregroundStyle(Ink.accent)
                            }.buttonStyle(.plain)
                        }
                    }
                    if !visit.tags.isEmpty {
                        Text(visit.tags.map { "#" + $0 }.joined(separator: "   ")).font(.callout)
                            .foregroundStyle(Ink.accent).textSelection(.enabled).accessibilityLabel("标签")
                            .accessibilityValue(visit.tags.joined(separator: "、"))
                    }
                    if !visit.notes.isEmpty {
                        Hairline()
                        Text(visit.notes).textSelection(.enabled).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !visit.photos.isEmpty {
                        Hairline()
                        Text("旅行相册").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 9) {
                            ForEach(visit.photos) { photo in
                                Button { viewingPhoto = photo } label: {
                                    if let image = library.thumbnail(for: photo) {
                                        GeometryReader { geo in
                                            Image(nsImage: image).resizable().scaledToFill()
                                                .frame(width: geo.size.width, height: geo.size.height)
                                        }.clipped()
                                    } else {
                                        Image(systemName: "photo").frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .foregroundStyle(Ink.muted).background(Ink.sidebar)
                                    }
                                }.frame(height: 80).buttonStyle(.plain).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .accessibilityLabel(photo.filename)
                            }
                        }
                    }
                    Hairline()
                    Text("创建于 " + AtlasDates.timestamp(visit.createdAt) + "  ·  修改于 " + AtlasDates.timestamp(visit.updatedAt))
                        .font(.caption).foregroundStyle(Ink.faint)
                }.padding(22)
            }
            Hairline()
            VStack(alignment: .leading, spacing: 10) {
                if deleting {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("删除「" + visit.placeName + "」的这次到访？").font(.headline).lineLimit(2)
                        Text(visit.journeyIDs.count > 1
                             ? "此记录将从全部 \(visit.journeyIDs.count) 本手记中删除，仅由它引用的照片也会移除。"
                             : "此记录和仅由它引用的照片会被移除。同一地点的其他到访会保留。")
                            .font(.caption).foregroundStyle(Ink.muted)
                    }.transition(motion.transition)
                }
                HStack {
                    if deleting {
                        Spacer()
                        Button("保留记录") { deleting = false }.buttonStyle(AtlasAction())
                            .accessibilityIdentifier("visit.delete.cancel")
                        Button("确认删除") {
                            do {
                                try library.deleteVisit(visit.id)
                                dismiss()
                            } catch {
                                failure = error.localizedDescription
                                deleting = false
                            }
                        }.buttonStyle(AtlasDeleteAction()).accessibilityIdentifier("visit.delete.confirm")
                            .accessibilityHint("删除这次到访和仅由它引用的照片")
                    } else {
                        Button("删除记录…") { deleting = true }.buttonStyle(AtlasAction())
                            .accessibilityIdentifier("visit.delete")
                        Spacer()
                        Button("编辑记录") { state.sheet = .visit(visit, nil, nil) }
                            .buttonStyle(AtlasAction(prominent: true)).accessibilityIdentifier("visit.edit")
                    }
                }
            }
            .padding(16).background(deleting ? Ink.sidebar : Ink.paper)
            .animation(motion.reveal, value: deleting)
        }.frame(width: 540, height: 475).background(Ink.paper)
            .alert("无法删除", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") {}
            } message: { Text(failure ?? "") }
            .sheet(item: $viewingPhoto) { selected in
                VisitAlbum(photos: visit.photos, initial: selected, library: library)
            }
    }

    private func dateBlock(_ title: String, _ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Ink.muted)
            Text(AtlasDates.string(date)).font(.body.weight(.medium)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
}

private struct VisitAlbum: View {
    let photos: [VisitPhoto]
    let initial: VisitPhoto
    let library: TravelLibrary
    @State private var offset: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion

    init(photos: [VisitPhoto], initial: VisitPhoto, library: TravelLibrary) {
        self.photos = photos
        self.initial = initial
        self.library = library
        _offset = State(initialValue: photos.firstIndex(where: { $0.id == initial.id }) ?? 0)
    }

    var body: some View {
        let current = photos.indices.contains(offset) ? photos[offset] : initial
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(current.filename).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(AtlasAction()).keyboardShortcut(.cancelAction)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Ink.sidebar)
                Group {
                    if let image = library.thumbnail(for: current, maxPixels: 2200) {
                        Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(current.filename)
                    } else {
                        Label("此图片无法读取。", systemImage: "photo").foregroundStyle(Ink.muted)
                    }
                }.id(current.id).transition(.opacity)
            }.clipShape(RoundedRectangle(cornerRadius: 10))
            if photos.count > 1 {
                HStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Button { offset -= 1 } label: { Image(systemName: "chevron.left").frame(width: 28, height: 28) }
                            .disabled(offset == 0).accessibilityLabel("上一张").help("上一张")
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Text("\(offset + 1) / \(photos.count)").monospacedDigit().font(.caption).foregroundStyle(Ink.muted)
                        Button { offset += 1 } label: { Image(systemName: "chevron.right").frame(width: 28, height: 28) }
                            .disabled(offset >= photos.count - 1).accessibilityLabel("下一张").help("下一张")
                            .keyboardShortcut(.rightArrow, modifiers: [])
                    }.buttonStyle(.plain).padding(.horizontal, 4).atlasGlass(radius: 14)
                    Spacer()
                }
            }
        }.padding(16).frame(width: 620, height: 455).background(Ink.paper)
            .animation(motion.reveal, value: current.id)
    }
}

private struct AtlasDeleteAction: ButtonStyle {
    @Environment(\.atlasMotion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14).frame(height: 34).foregroundStyle(.white)
            .background(Color(red: 0.62, green: 0.20, blue: 0.16), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(motion.response, value: configuration.isPressed)
    }
}
