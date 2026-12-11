// Where is my journal kept? A colophon closes the atlas with its contents,
// paper choice, and provenance. Native file pickers handle the handoff.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct ArchiveExport: Identifiable {
    let id = UUID()
    let url: URL
}

struct PhoneLibraryScreen: View {
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @AppStorage("atlas.appearance") private var appearance = "system"
    @AppStorage("atlas.reduceMotion") private var reduceMotion = false
    @State private var exporting: ArchiveExport?
    @State private var staging: URL?
    @State private var importing = false
    @State private var restoreURL: URL?
    @State private var notice: String?
    @State private var hasRecovery = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Atlas").font(.system(.largeTitle, design: .serif).italic())
                        Text("已收藏 \(library.journeys.count) 段旅行 · \(library.visits.count) 次到访")
                            .font(.subheadline).foregroundStyle(PhoneInk.muted)
                    }.padding(.vertical, 12)
                }.listRowBackground(PhoneInk.paper)
                Section {
                    Button { prepareExport() } label: { Label("导出完整备份", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("library.export")
                    Button { importing = true } label: { Label("从备份恢复", systemImage: "arrow.counterclockwise") }
                        .accessibilityIdentifier("library.restore")
                    if hasRecovery {
                        Button { restoreURL = library.recoveryURL } label: { Label("恢复到上一次替换前", systemImage: "clock.arrow.circlepath") }
                    }
                    if library.isWorking { ProgressView("正在处理资料库…") }
                } header: { Text("旅行资料") } footer: {
                    Text("旅行、到访和照片原件都保存在本机。完整备份可以在 iPhone 和 Mac 之间互相恢复。")
                }.disabled(library.isWorking).listRowBackground(PhoneInk.surface)
                PhoneLocationSection(library: library, saved: state.showPlace)
                Section {
                    Picker("外观", selection: $appearance) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }.pickerStyle(.menu)
                    Toggle("减少动态效果", isOn: $reduceMotion)
                    NavigationLink {
                        MapColophon()
                    } label: { Label("地图来源与许可", systemImage: "globe.asia.australia") }
                }.listRowBackground(PhoneInk.surface)
            }
            .scrollContentBackground(.hidden)
            .background(PhoneInk.paper)
            .foregroundStyle(PhoneInk.text)
            .navigationTitle("资料库")
            .onAppear { refreshRecovery() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(exportedAs: "app.atlas.travel.archive", conformingTo: .data)]) { result in
                switch result {
                case .success(let url): restoreURL = url
                case .failure(let error): if (error as NSError).code != NSUserCancelledError { notice = error.localizedDescription }
                }
            }
            .sheet(item: $exporting, onDismiss: cleanup) { item in
                PhoneExportPicker(url: item.url) { saved in
                    exporting = nil
                    if saved { notice = "已将完整备份保存到所选位置。" }
                }.ignoresSafeArea()
            }
            .alert("替换当前旅行资料？", isPresented: Binding(get: { restoreURL != nil }, set: { if !$0 { restoreURL = nil } }), presenting: restoreURL) { url in
                Button("取消", role: .cancel) {}
                Button("恢复备份", role: .destructive) { restore(url) }
            } message: { url in
                Text("“\(url.lastPathComponent)”将替换本机全部旅行和照片。Atlas 会先保存一份替换前的备份。")
            }
            .alert("旅行资料库", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("完成") {}
            } message: { Text(notice ?? "") }
        }
    }

    private func refreshRecovery() { hasRecovery = FileManager.default.fileExists(atPath: library.recoveryURL.path) }
    private func cleanup() {
        if let staging { try? FileManager.default.removeItem(at: staging) }
        staging = nil
    }

    private func prepareExport() {
        guard !library.isWorking, staging == nil else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Atlas-export-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            staging = directory
            let date = String(Date.now.formatted(.iso8601).prefix(10))
            let url = directory.appendingPathComponent("Atlas-" + date + ".atlasarchive")
            Task {
                do { try await library.transferArchive(at: url, restoring: false); exporting = ArchiveExport(url: url) }
                catch { cleanup(); notice = error.localizedDescription }
            }
        } catch { cleanup(); notice = error.localizedDescription }
    }

    private func restore(_ url: URL) {
        Task {
            do {
                try await library.transferArchive(at: url, restoring: true)
                refreshRecovery()
                notice = "已恢复 \(library.journeys.count) 段旅行和 \(library.visits.count) 次到访。"
            } catch { notice = error.localizedDescription }
        }
    }
}

private struct PhoneExportPicker: UIViewControllerRepresentable {
    let url: URL
    let completion: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (Bool) -> Void
        init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(!urls.isEmpty) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(false) }
    }
}

private struct MapColophon: View {
    @State private var fullLicense = false
    var body: some View {
        List {
            Section("世界底图和城市") {
                Text("世界国界与城市资料来自 Natural Earth 公有领域数据。国家与属地沿用该版本的地理分组。")
                Link("Natural Earth · 使用条款", destination: URL(string: "https://www.naturalearthdata.com/about/terms-of-use/")!)
            }
            Section("中国大陆行政区") {
                Text("Cheng、Xiao、Wang 与 Hu（2026）的 CTAmap v2。Atlas 对 2026 年 1 月的边界做了裁切与简化。")
                Link("CTAmap v2 · 原始数据", destination: URL(string: "https://doi.org/10.5281/zenodo.22179207")!)
                Link("知识共享署名 4.0 国际许可", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
            Section("离线说明") {
                Text("搜索目录、边界、制图纹理和路线计算随应用安装。行政边界有版本差异，未收录的地点可在所属区域下手动确认。")
                DisclosureGroup("完整来源与署名", isExpanded: $fullLicense) {
                    Text(sourceNotice).font(.footnote).textSelection(.enabled)
                }
            }
        }.scrollContentBackground(.hidden).background(PhoneInk.paper)
            .navigationTitle("地图来源").navigationBarTitleDisplayMode(.inline)
    }
    private var sourceNotice: String {
        guard let url = Bundle.main.url(forResource: "AtlasMapSources", withExtension: "txt", subdirectory: "Geography"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return GeoCatalog.mapCreditDetail }
        return text
    }
}
