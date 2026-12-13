import SwiftUI

/// One presentation slot per screen. Stacking several `.sheet`/`.alert`
/// modifiers on the same view silently drops all but the last one on iOS 16,
/// so every screen routes its presentations through a single enum.
struct ActiveSheet: Identifiable {
    let id = UUID()
    let kind: Kind

    enum Kind {
        case share([Any])
        case prompt(PromptState)
        case move(Recording)
        case export(Recording)
    }
}

struct PromptState {
    var title: String
    var placeholder: String = "Nhập tên"
    var initialText: String = ""
    var confirmTitle: String = "Lưu"
    var onConfirm: (String) -> Void
}

struct TextPromptSheet: View {
    let state: PromptState
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool

    init(state: PromptState) {
        self.state = state
        _text = State(initialValue: state.initialText)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                EchoBackground()

                VStack(spacing: 16) {
                    TextField(state.placeholder, text: $text)
                        .font(.echo(16))
                        .foregroundStyle(Echo.text)
                        .padding(14)
                        .background(Echo.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Echo.border, lineWidth: 1)
                        )
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(confirm)

                    PrimaryButton(state.confirmTitle, systemImage: "checkmark") {
                        confirm()
                    }
                    .opacity(trimmed.isEmpty ? 0.5 : 1)
                    .disabled(trimmed.isEmpty)

                    Spacer(minLength: 0)
                }
                .padding(20)
            }
            .navigationTitle(state.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Huỷ") { dismiss() }
                        .font(.echo(14, .semibold))
                }
            }
        }
        .presentationDetents([.height(240)])
        .tint(Echo.accent)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                focused = true
            }
        }
    }

    private func confirm() {
        guard !trimmed.isEmpty else { return }
        state.onConfirm(trimmed)
        dismiss()
    }
}
