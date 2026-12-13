import SwiftUI

struct FolderPickerSheet: View {
    let recording: Recording
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var newName = ""

    var body: some View {
        NavigationStack {
            ZStack {
                EchoBackground()

                ScrollView {
                    VStack(spacing: 10) {
                        optionRow(title: "Chưa xếp thư mục", icon: "tray", selected: recording.folderID == nil) {
                            store.move(recording, to: nil)
                            dismiss()
                        }

                        ForEach(store.folders) { folder in
                            optionRow(
                                title: folder.name,
                                icon: "folder.fill",
                                selected: recording.folderID == folder.id
                            ) {
                                store.move(recording, to: folder.id)
                                dismiss()
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(title: "Thư mục mới")
                            HStack(spacing: 10) {
                                TextField("Tên thư mục", text: $newName)
                                    .font(.echo(14))
                                    .foregroundStyle(Echo.text)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 11)
                                    .background(Echo.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                                Button {
                                    if let folder = store.createFolder(name: newName) {
                                        store.move(recording, to: folder.id)
                                        newName = ""
                                        dismiss()
                                    }
                                } label: {
                                    Text("Tạo")
                                        .font(.echo(14, .semibold))
                                        .foregroundStyle(Echo.ink)
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 12)
                                        .background(Echo.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, Echo.screenPadding)
                    .padding(.vertical, 16)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Chuyển thư mục")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                        .font(.echo(14, .semibold))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(Echo.accent)
    }

    private func optionRow(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? Echo.accent : Echo.muted)
                    .frame(width: 30, height: 30)
                    .background(Echo.surface2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                Text(title)
                    .font(.echo(14.5, .medium))
                    .foregroundStyle(Echo.text)

                Spacer()

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Echo.accent)
                }
            }
            .padding(12)
            .background(Echo.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? Echo.accent.opacity(0.4) : Echo.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
