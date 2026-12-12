import ImageIO
import SceneKit
// Which places shaped this year? A brass meridian surrounds an ink globe.
// The sphere is the stage. Its graticule and local chart share one projection.
import SwiftUI

private enum GlobePrint {
  private static let base: CGImage? = {
    guard let url = AtlasResources.bundle.url(forResource: "AtlasBluePlate", withExtension: "png"),
      let source = CGImageSourceCreateWithURL(url as CFURL, nil)
    else { return nil }
    return CGImageSourceCreateImageAtIndex(
      source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
  }()
  static func texture(_ catalog: GeoCatalog, _ ids: Set<String>) -> CGImage? {
    let width = 2048
    let height = Int(2 * AtlasProjection.polarY * Double(width) / 360)
    guard
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let box = CGRect(x: 0, y: 0, width: width, height: height)
    ctx.setFillColor(red: 0.075, green: 0.2, blue: 0.22, alpha: 1)
    ctx.fill(box)
    if let base { ctx.draw(base, in: box) }
    ctx.translateBy(x: box.midX, y: box.midY)
    ctx.scaleBy(x: box.width / 360, y: -box.height / (2 * AtlasProjection.polarY))
    ctx.setLineWidth(0.12)
    ctx.setStrokeColor(red: 0.9, green: 1, blue: 1, alpha: 0.24)
    for i in stride(from: -180, through: 180, by: 15) {
      let x = Double(i)
      ctx.move(to: .init(x: x, y: -105))
      ctx.addLine(to: .init(x: x, y: 105))
      if abs(i) < 90 {
        let y = AtlasProjection.northing(x)
        ctx.move(to: .init(x: -180, y: y))
        ctx.addLine(to: .init(x: 180, y: y))
      }
    }
    ctx.strokePath()
    ctx.setFillColor(red: 1, green: 0.76, blue: 0.42, alpha: 1)
    for id in ids {
      guard !Task.isCancelled else { return nil }
      guard let region = catalog.regionsByID[id] else { continue }
      for part in region.coarsePolygons.isEmpty ? region.polygons : region.coarsePolygons {
        for ring in part.rings {
          ctx.addLines(between: ring.map(AtlasProjection.project))
          ctx.closePath()
        }
        ctx.fillPath(using: .evenOdd)
      }
    }
    return ctx.makeImage()
  }
}

@MainActor private final class GlobeModel: ObservableObject {
  let scene = SCNScene()
  let axis = SCNNode(), earth = SCNNode()
  let material = SCNMaterial()
  init() {
    var points = [SCNVector3]()
    var uv = [CGPoint]()
    var indices = [Int32]()
    for i in 0...72 {
      let latitude = 90 - Double(i) * 2.5
      let lat = latitude * .pi / 180
      for j in 0...144 {
        let lon = (Double(j) * 2.5 - 180) * .pi / 180
        points.append(.init(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon)))
        uv.append(
          .init(
            x: Double(j) / 144,
            y: 0.5 - AtlasProjection.northing(latitude) / (2 * AtlasProjection.polarY)))
        if i < 72 && j < 144 {
          let k = Int32(i * 145 + j)
          indices += [k, k + 145, k + 1, k + 1, k + 145, k + 146]
        }
      }
    }
    earth.geometry = SCNGeometry(
      sources: [.init(vertices: points), .init(normals: points), .init(textureCoordinates: uv)],
      elements: [.init(indices: indices, primitiveType: .triangles)])
    material.diffuse.contents = CGColor(gray: 0.23, alpha: 1)
    material.lightingModel = .lambert
    earth.geometry?.materials = [material]
    axis.addChildNode(earth)
    scene.rootNode.addChildNode(axis)
    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.camera?.usesOrthographicProjection = true
    camera.camera?.orthographicScale = 1.045
    camera.position.z = 4
    scene.rootNode.addChildNode(camera)
    for ambient in [true, false] {
      let node = SCNNode()
      node.light = SCNLight()
      node.light?.type = ambient ? .ambient : .directional
      node.light?.intensity = ambient ? 340 : 950
      node.eulerAngles = SCNVector3(-0.44, -0.56, 0)
      scene.rootNode.addChildNode(node)
    }
  }
  var lon = 0.0, lat = 0.0
  func look(_ x: Double, _ y: Double, animated: Bool) {
    lon = AtlasProjection.nearestLongitude(x, to: lon)
    lat = min(88, max(-88, y))
    SCNTransaction.begin()
    SCNTransaction.animationDuration = animated ? 0.58 : 0
    SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    earth.eulerAngles.y = .init(-lon * Double.pi / 180)
    axis.eulerAngles.x = .init(lat * Double.pi / 180)
    SCNTransaction.commit()
  }
}

@MainActor private struct GlobeSurface {
  let model: GlobeModel
  func make() -> SCNView {
    let view = SCNView(frame: .zero)
    view.backgroundColor = .clear
    view.scene = model.scene
    view.rendersContinuously = false
    view.antialiasingMode = .multisampling2X
    return view
  }
}
#if os(iOS)
  extension GlobeSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView { make() }
    func updateUIView(_ view: SCNView, context: Context) {}
  }
#else
  extension GlobeSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> SCNView { make() }
    func updateNSView(_ view: SCNView, context: Context) {}
  }
#endif

struct YearGlobe: View {
  let index: JournalIndex
  let catalog: GeoCatalog
  @StateObject private var model = GlobeModel()
  @State private var year: Int?
  @State private var month = 12
  @State private var drag: CGPoint?
  @State private var playing = false
  @Environment(\.atlasMotion) private var motion
  @Environment(\.scenePhase) private var phase
  @Environment(\.isEnabled) private var enabled
  private var selected: Int {
    year.flatMap { index.years.contains($0) ? $0 : nil } ?? index.years.first
      ?? AtlasDates.year(Date())
  }
  private let gold = Color(red: 1, green: 0.83, blue: 0.55)
  var body: some View {
    let visits = index.through(year: selected, month: month)
    let months = Set((index.calendarMonths[selected] ?? [:]).keys)
    let ids = visits.regions
    GeometryReader { geo in
      let wide = geo.size.width > 700 || geo.size.height < 360
      VStack(spacing: 16) {
        let layout =
          wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
          VStack(alignment: .leading, spacing: 12) {
            Text("年度回望   —   \(month) 月").tracking(2).foregroundStyle(gold)
            Menu {
              ForEach(index.years, id: \.self) { y in
                Button(String(y)) {
                  playing = false
                  year = y
                  month = 12
                }
              }
            } label: {
              HStack {
                Text(String(selected)).font(
                  .custom("Baskerville", size: geo.size.width > 760 ? 100 : 54))
                Image(systemName: "chevron.down")
              }
            }.buttonStyle(.plain).fixedSize()
            Text(visits.latest.map { "\(visits.count) 次到访 · 最近一站 \($0.placeName)" } ?? "这段时间还没有记录")
              .font(.headline).lineLimit(2)
            Button {
              playing.toggle()
            } label: {
              Label(playing ? "暂停" : "回看这一年", systemImage: playing ? "pause.fill" : "play.fill")
            }.buttonStyle(.bordered).tint(gold).disabled(index.timeline.isEmpty)
          }.frame(maxWidth: .infinity, alignment: .leading)
          ZStack {
            Circle().stroke(gold.opacity(0.38), lineWidth: 0.75)
            Circle().stroke(gold.opacity(0.6), style: StrokeStyle(lineWidth: 4, dash: [1, 8]))
            GlobeSurface(model: model).padding(6).allowsHitTesting(false)
          }.aspectRatio(1, contentMode: .fit).contentShape(Circle())
            .gesture(
              DragGesture().onChanged { v in
                if playing { playing = false }
                let origin = drag ?? CGPoint(x: model.lon, y: model.lat)
                if drag == nil { drag = origin }
                model.look(
                  origin.x - v.translation.width * 0.4, origin.y + v.translation.height * 0.4,
                  animated: false)
              }.onEnded { _ in drag = nil }
            )
            .accessibilityLabel("地球仪，已点亮 \(ids.count) 个区域")
        }
        HStack(spacing: 0) {
          ForEach(1...12, id: \.self) { m in
            Button {
              playing = false
              month = m
            } label: {
              VStack {
                Circle().fill(months.contains(m) ? gold : Color.clear).frame(width: 4, height: 4)
                Rectangle().frame(width: 1, height: m == month ? 18 : 9)
                Text(String(m)).font(.caption.monospacedDigit())
              }
              .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(m == month ? gold : .white.opacity(0.8))
              .accessibilityLabel("\(m) 月")
          }
        }.simultaneousGesture(
          DragGesture(minimumDistance: 6).onChanged { v in
            playing = false
            month = max(1, min(12, Int(v.location.x / max(1, geo.size.width) * 12) + 1))
          })
      }.frame(maxHeight: .infinity)
    }.padding(24).background(Color(red: 0.046, green: 0.12, blue: 0.13)).foregroundStyle(.white)
      .task(id: ids) {
        try? await Task.sleep(for: .milliseconds(55))
        guard !Task.isCancelled else { return }
        let worker = Task.detached(priority: .userInitiated) { [catalog] in
          GlobePrint.texture(catalog, ids)
        }
        let result = await withTaskCancellationHandler {
          await worker.value
        } onCancel: {
          worker.cancel()
        }
        if !Task.isCancelled, let result { model.material.diffuse.contents = result }
      }
      .onChange(of: visits.latest, initial: true) { old, new in
        model.look(
          new?.longitude ?? 105, new?.latitude ?? 30, animated: old != nil && !motion.reduced)
      }
      .onChange(of: phase) { _, _ in playing = false }
      .onDisappear { playing = false }
      .onChange(of: enabled) { _, value in if !value { playing = false } }
      .onChange(of: selected) { _, _ in playing = false }
      .onChange(of: index.timeline.isEmpty) { _, empty in if empty { playing = false } }
      .task(id: playing) {
        guard playing else { return }
        for m in (month == 12 ? 1 : month + 1)...12 where months.contains(m) {
          month = m
          do { try await Task.sleep(for: .seconds(1.25)) } catch { return }
        }
        playing = false
      }
  }
}
