import SwiftUI

/// Past chats. Tap to open, swipe to delete.
struct HistoryView: View {
    @Binding var showSettings: Bool
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var renaming: Conversation?
    @State private var newTitle = ""

    /// Chats whose title or messages contain the search text.
    private var shown: [Conversation] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.sorted }
        return store.sorted.filter { conversation in
            conversation.title.localizedCaseInsensitiveContains(query)
                || conversation.messages.contains { $0.content.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        store.currentID = nil
                        dismiss()
                    } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                    }
                }
                .listRowBackground(Theme.surface)

                if !store.conversations.isEmpty {
                    Section(search.isEmpty ? "Recents" : "Results") {
                        ForEach(shown) { conversation in
                            Button {
                                store.currentID = conversation.id
                                dismiss()
                            } label: {
                                row(conversation)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") {
                                    newTitle = conversation.title
                                    renaming = conversation
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    store.delete(conversation.id)
                                }
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { shown[$0].id }
                            for id in ids {
                                store.delete(id)
                            }
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Chats")
            .searchable(text: $search, prompt: "Search chats")
            .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $newTitle)
                Button("Save") {
                    if let renaming { store.rename(renaming.id, to: newTitle) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                        showSettings = true
                    } label: {
                        HStack(spacing: 6) {
                            StatusDot(status: store.status)
                            Image(systemName: "gearshape")
                        }
                    }
                    .accessibilityLabel("Settings. Server: \(store.status.label)")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func row(_ conversation: Conversation) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title)
                    .lineLimit(1)
                Text(conversation.updatedAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if conversation.id == store.currentID {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
    }
}
