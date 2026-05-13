import AppKit
import SwiftUI

struct ClickyNotesView: View {
    @ObservedObject private var store = ClickyNotesStore.shared
    @State private var draft = ""
    @State private var savedMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            composer
            notesList
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ClickyGlyphView(size: 14, glow: true)
            Text("Clicky Notes")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            Text("\(store.notes.count)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer()
            if let savedMessage {
                Text(savedMessage)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(ClickyBrand.blue)
                    .transition(.opacity)
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Capture a note...", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .lineLimit(1...3)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )

            Button {
                saveDraft()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
    }

    @ViewBuilder
    private var notesList: some View {
        if store.notes.isEmpty {
            VStack(spacing: 8) {
                ClickyGlyphView(size: 24, glow: true)
                    .opacity(0.75)
                Text("No notes yet")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("Save a Clicky response or say \"take a note\".")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(store.notes) { note in
                        ClickyNoteRow(note: note)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func saveDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if ClickyNoteCaptureService.shared.captureExplicit(body: text, source: .manual) != nil {
            draft = ""
            showSavedMessage("Saved")
        }
    }

    private func showSavedMessage(_ message: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            savedMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeOut(duration: 0.18)) {
                savedMessage = nil
            }
        }
    }
}

private struct ClickyNoteRow: View {
    let note: ClickyNote
    @ObservedObject private var store = ClickyNotesStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                ClickyGlyphView(size: 9, glow: note.pinned)
                Text(note.title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Spacer()
                Text(note.source.title)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Text(note.body)
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(3)

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note.body, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.plain)

                Button {
                    store.togglePinned(note)
                } label: {
                    Image(systemName: note.pinned ? "pin.fill" : "pin")
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    store.remove(note)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(note.pinned ? 0.10 : 0.06))
        )
    }
}
