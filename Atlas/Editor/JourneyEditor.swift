// Question — What shall I call this journey, and what ties its stops together?
// Metaphor — The opening leaf of a travel diary, with the title written directly on the page.
// Temperature — Quiet, personal and warm.
// Stage — A writing sheet above the journal; its title and the writer’s own words carry the composition.
import SwiftUI

struct JourneyEditor: View {
    @ObservedObject var library: TravelLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion
    @State private var draft: Journey
    @State private var selection: Set<UUID>
    @State private var failure: String?
    private let catalog: GeoCatalog?
    private let creating: Bool
    private let onSave: ((UUID) -> Void)?

    init(library: TravelLibrary, journey: Journey? = nil, catalog: GeoCatalog? = nil,
         onSave: ((UUID) -> Void)? = nil) {
        self.library = library
        self.catalog = catalog
        self._draft = State(initialValue: journey ?? Journey())
        _selection = State(initialValue: library.visitIDs(in: journey))
        self.creating = journey == nil
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: selection.isEmpty ? 19 : 13) {
                    HStack {
                        Text(creating ? "新建旅行" : "编辑旅行").font(.caption.weight(.semibold)).tracking(1.1)
                        Spacer()
                        Image(systemName: "book.pages").accessibilityHidden(true)
                    }.foregroundStyle(Ink.muted)
                    EditorTitle(prompt: "例如，春日的关西", label: "旅行名称", text: $draft.name,
                                id: "journey.name", focusOnAppear: true)
                    if let catalog, !library.visits.isEmpty {
                        JourneyVisitsField(catalog: catalog, visits: library.visits, journeys: library.journeys,
                                           selection: $selection)
                        Hairline()
                    }
                    EditorField(title: "旅行手记") {
                        EditorNote(title: "旅行手记", prompt: "记下这段旅行的故事…", text: $draft.notes,
                                   id: "journey.notes", height: selection.isEmpty ? 115 : 90)
                    }
                    if let failure { EditorFailure(text: failure).transition(motion.transition) }
                }
                .padding(26).frame(maxWidth: .infinity, alignment: .leading)
            }
            Hairline()
            EditorFooter(primaryTitle: creating ? "创建旅行" : "保存修改", saveID: "journey.save",
                         disabled: draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                         busy: library.isWorking, cancel: { dismiss() }, save: save) {
                if library.isWorking { ProgressView().controlSize(.small) }
            }
        }.journalSheet(width: 495, height: catalog != nil && !library.visits.isEmpty ? 556 : 378)
        .background(Ink.paper)
        .disabled(library.isWorking).interactiveDismissDisabled(library.isWorking)
        .animation(motion.response, value: failure)
    }

    private func save() {
        Task {
            do {
                if selection.isEmpty && creating { try library.save(draft) }
                else { try await library.saveFromEditor(draft, including: selection) }
                onSave?(draft.id)
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
