// Which chapter should I open? A typeset contents leaf and full-bleed book jackets.
// Warm paper for the index, photographic ink for each individual trip.
import SwiftUI

struct AtlasContents: View {
  let index: JournalIndex
  let catalog: GeoCatalog
  let close: () -> Void
  let go: (Int) -> Void
  @State private var hover: Int?
  private let labels = ["足迹地图", "旅行手记", "时间线", "地点索引", "年度回望"]
  private var notes: [String] {
    [
      index.timeline.first?.placeName ?? "记下第一站", index.orderedJourneys.first?.name ?? "新建旅行",
      index.timeline.first.map { AtlasDates.string($0.arrival) } ?? "按时间翻阅",
      "\(index.countries.count) 个国家与地区 · \(index.cities.count) 座城市", "地球仪与足迹统计",
    ]
  }
  var body: some View {
    GeometryReader { geo in
      let wide = geo.size.width > 740
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text("图集目录").font(.custom("Songti SC", size: wide ? 46 : 32))
            Spacer()
            Button(action: close) {
              Image(systemName: "xmark").frame(width: 42, height: 42).background(
                .quaternary, in: Circle())
            }
            .keyboardShortcut(.cancelAction).accessibilityLabel("收起目录")
          }.padding(.bottom, 22)
          ForEach(0..<5, id: \.self) { i in
            Divider()
            Button {
              go(i)
            } label: {
              HStack(spacing: wide ? 26 : 13) {
                Text("0\(i+1)").font(.custom("Baskerville-Italic", size: 20)).foregroundStyle(
                  Ink.muted)
                VStack(alignment: .leading, spacing: 6) {
                  Text(labels[i]).font(.custom("Songti SC", size: wide ? 29 : 23)).tracking(2)
                  if !wide { Text(notes[i]).font(.caption).foregroundStyle(Ink.muted).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                preview(i).frame(width: wide ? 196 : 66, height: wide ? 62 : 44)
                  .accessibilityHidden(true)
                if wide {
                  Text(notes[i]).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                  Text("⌘ \(i+1)").foregroundStyle(Ink.muted)
                }
                Image(systemName: "arrow.up.right").font(.callout)
              }.padding(.vertical, 10).frame(
                minHeight: wide ? min(110, max(82, geo.size.height * 0.127)) : 86
              )
              .contentShape(Rectangle()).foregroundStyle(hover == i ? Ink.accent : Ink.text)
              .offset(x: hover == i ? 4 : 0)
            }.onHover { inside in hover = inside ? i : nil }.accessibilityIdentifier("nav.\(i)")
          }
          Divider()
          Button {
            go(5)
          } label: {
            Label("设置与资料库", systemImage: "gearshape").padding(.vertical, 20)
          }.accessibilityIdentifier("settings.open")
        }.buttonStyle(.plain).padding(.horizontal, wide ? geo.size.width * 0.079 : 22)
          .padding(.top, wide ? 51 : 24).foregroundStyle(Ink.text)
      }
    }.background(Ink.paper.ignoresSafeArea())
  }

  @ViewBuilder private func preview(_ i: Int) -> some View {
    if i == 3, !index.countries.isEmpty {
      HStack {
        ForEach(index.countries.prefix(3)) { group in
          if let region = catalog.regionsByID[group.regionID] { RegionImprint(region: region) }
        }
      }.foregroundStyle(Ink.accent)
    } else if i == 1, let id = index.orderedJourneys.first?.id,
      let stops = index.visitsByJourney[id], !stops.isEmpty
    {
      JourneyImprint(visits: stops, catalog: catalog, style: .cover).mask(
        LinearGradient(
          colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
    } else if i == 2 {
      HStack(spacing: 2) {
        ForEach(1...12, id: \.self) { m in
          Capsule().fill(Ink.accent).frame(
            width: 2,
            height: CGFloat(
              min(
                50,
                7 + 4
                  * index.timeline.prefix(120).filter {
                    AtlasDates.calendar.component(.month, from: $0.arrival) == m
                  }.count)))
        }
      }
    } else {
      Image(
        systemName: ["map", "book", "calendar", "mappin.and.ellipse", "globe.asia.australia.fill"][
          i]
      ).font(.system(size: 34, weight: .light)).foregroundStyle(Ink.accent)
    }
  }
}

struct AtlasJacket: View {
  let index: JournalIndex
  let library: TravelLibrary
  let catalog: GeoCatalog
  let open: (Journey) -> Void
  let all: () -> Void
  @State private var current: UUID?
  @State private var artMode = false
  @State private var photo: CGImage?
  @Environment(\.atlasMotion) private var motion
  var body: some View {
    let books = index.orderedJourneys
    let n = books.firstIndex { $0.id == current } ?? 0
    if books.indices.contains(n) {
      let book = books[n]
      let stops = index.visitsByJourney[book.id] ?? []
      let asset = stops.lazy.compactMap { $0.photos.first }.first
      let fuji =
        artMode
        || (asset == nil
          && stops.contains { abs($0.latitude - 35.36) < 0.45 && abs($0.longitude - 138.73) < 0.55 })
      GeometryReader { g in
        let large = g.size.width > 700
        ZStack(alignment: .bottomLeading) {
          Ink.ocean
          if fuji {
            Image("Fuji", bundle: AtlasResources.bundle).resizable().scaledToFill()
              .frame(
                width: g.size.width, height: g.size.height, alignment: large ? .center : .trailing
              ).clipped()
          } else if let photo {
            Image(decorative: photo, scale: 1).resizable().scaledToFill().frame(
              width: g.size.width, height: g.size.height
            ).clipped()
          } else if !stops.isEmpty {
            JourneyImprint(visits: stops, catalog: catalog, style: .cover).id(book.id)
          } else {
            Image(systemName: "book.pages").font(.system(size: 94, weight: .thin)).frame(
              maxWidth: .infinity, maxHeight: .infinity)
          }
          if large {
            LinearGradient(
              colors: [Ink.paper.opacity(0.96), Ink.paper.opacity(0)], startPoint: .top,
              endPoint: .bottom
            )
            .frame(height: 135).frame(maxHeight: .infinity, alignment: .top)
          }
          LinearGradient(
            colors: [.clear, Color.black.opacity(0.45), Color.black.opacity(0.88)],
            startPoint: .top, endPoint: .bottom)
          VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            Text("旅行手记    —    " + String(format: "%02d", books.count - n)).tracking(2).font(
              .caption.bold())
            Text(book.name).font(.custom("Songti SC", size: large ? 66 : 40)).lineLimit(2)
              .minimumScaleFactor(0.6)
            if !stops.isEmpty {
              Text(stops.prefix(5).map(\.placeName).joined(separator: "   ·   ")).lineLimit(1)
              Text(JournalDates.range(stops)).font(.callout.monospacedDigit())
            }
            Button {
              open(book)
            } label: {
              Label("打开手记", systemImage: "book").padding(.horizontal, 18).frame(minHeight: 44)
                .foregroundStyle(.black).background(.white, in: Capsule())
            }
            .accessibilityIdentifier("journey.row." + book.id.uuidString)
            Divider().overlay(.white.opacity(0.5)).padding(.top, 12)
            HStack {
              Button(action: all) { Label("全部手记", systemImage: "square.grid.2x2") }
              Spacer()
              Button {
                current = books[n - 1].id
              } label: {
                Image(systemName: "chevron.left").frame(width: 38, height: 44)
              }.disabled(n == 0).accessibilityLabel("上一本")
              Text("\(n+1) / \(books.count)").monospacedDigit()
              Button {
                current = books[n + 1].id
              } label: {
                Image(systemName: "chevron.right").frame(width: 38, height: 44)
              }.disabled(n + 1 >= books.count).accessibilityLabel("下一本")
            }
          }.padding(large ? 46 : 20).padding(.bottom, large ? 0 : 60).id(book.id).transition(.opacity)
        }.foregroundStyle(.white).buttonStyle(.plain).clipped()
          .overlay(alignment: .topTrailing) {
            Button {
              withAnimation(motion.reveal) { artMode.toggle() }
            } label: {
              Image(systemName: artMode ? "map" : "mountain.2").frame(width: 40, height: 40)
                .background(.regularMaterial, in: Circle())
            }.buttonStyle(.plain).padding(14).padding(.top, large ? 60 : 0).accessibilityLabel(
              artMode ? "恢复旅行封面" : "预览富士山插画")
          }
          .simultaneousGesture(
            DragGesture(minimumDistance: 28).onEnded { v in
              guard abs(v.translation.width) > abs(v.translation.height) else { return }
              let target = n + (v.translation.width < 0 ? 1 : -1)
              if books.indices.contains(target) { current = books[target].id }
            })
      }.animation(motion.reveal, value: book.id)
        .onChange(of: book.id) { _, _ in artMode = false }
        .task(id: asset?.id) {
          photo = nil
          guard let asset else { return }
          try? await Task.sleep(for: .milliseconds(120))
          guard !Task.isCancelled, let data = try? library.imageData(for: asset) else { return }
          let image = await Task.detached { PhotoAsset.thumbnail(data, maxPixels: 2000) }.value
          if !Task.isCancelled { photo = image }
        }
    }
  }
}
