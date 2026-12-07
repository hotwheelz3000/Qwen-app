import SwiftUI

/// Past chats. Tap to open, swipe to delete.
struct HistoryView: View {
    @Binding var showSettings: Bool
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss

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
                    Section("Recents") {
                        ForEach(store.sorted) { conversation in
                            Button {
                                store.currentID = conversation.id
                                dismiss()
                            } label: {
                                row(conversation)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { store.sorted[$0].id }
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
