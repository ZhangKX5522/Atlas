// Question — What gives this journey its name and its story?
// Metaphor — The title leaf of a personal travel notebook.
// Temperature — Warm, spacious, with the writer's own title as the display type.
// Stage — A writing sheet above the travel journal.
import SwiftUI

struct PhoneJourneyEditor: View {
    @ObservedObject private var library: TravelLibrary
    @State private var original: Journey
    private let creating: Bool
    private let onSaved: (Journey) -> Void
    @State private var draft: Journey
    @State private var failure: String?
    @State private var discard = false
    @FocusState private var naming: Bool
    private let cancel: () -> Void

    init(library: TravelLibrary, journey: Journey?, cancel: @escaping () -> Void, onSaved: @escaping (Journey) -> Void) {
        self.library = library
        self.creating = journey == nil
        let entry = journey ?? Journey()
        _original = State(initialValue: entry)
        self.cancel = cancel
        self.onSaved = onSaved
        _draft = State(initialValue: entry)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PhoneEditorField(title: "旅行名称") {
                        TextField("给这段旅行起个名字", text: $draft.name, axis: .vertical)
                            .font(.system(.largeTitle, design: .serif, weight: .semibold))
                            .lineLimit(1...3).focused($naming).accessibilityIdentifier("journey.name")
                        Divider()
                    }
                    PhoneEditorField(title: "旅行手记") {
                        TextField("写下这段旅行的故事…", text: $draft.notes, axis: .vertical)
                            .lineLimit(4...12).phoneWritingField().accessibilityIdentifier("journey.notes")
                    }
                }.padding(21)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(PhoneInk.paper).foregroundStyle(PhoneInk.text)
            .navigationTitle(creating ? "新建旅行" : "编辑旅行").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if draft == original { cancel() } else { discard = true } }.accessibilityIdentifier("journey.cancel")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                PhoneSaveBar(title: creating ? "创建旅行" : "保存修改", id: "journey.save",
                             ready: !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !library.isWorking,
                             busy: false, save: save)
            }
            .alert("未能保存旅行", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") { failure = nil }
            } message: { Text(failure ?? "") }
            .confirmationDialog("放弃此页修改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { cancel() }
                Button("继续编辑", role: .cancel) {}
            }
        }
        .tint(PhoneInk.accent).interactiveDismissDisabled(draft != original)
        .onAppear { if creating { naming = true } }
        .presentationDragIndicator(.visible)
    }

    private func save() {
        do {
            let valid = try RecordValidation.journey(draft)
            try library.save(valid)
            let stored = library.journeys.first { $0.id == valid.id } ?? valid
            onSaved(stored)
        } catch { failure = error.localizedDescription }
    }
}
