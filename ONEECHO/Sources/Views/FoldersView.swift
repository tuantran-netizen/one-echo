import SwiftUI

struct FoldersView: View {
    @EnvironmentObject private var store: LibraryStore
    var onOpen: (UUID) -> Void
    var onOpenAll: () -> Void

    @State private var sheet: ActiveSheet?
    @State private var deleteTarget: Folder?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                allCard

                if store.folders.isEmpty {
                    EmptyStateView(
                        icon: "folder",
                        title: "Chưa có thư mục",
                        message: "Gom bản ghi theo môn học, dự án hoặc cuộc họp để tìm lại nhanh hơn.",
                        actionTitle: "Tạo thư mục",
                        action: { createFolder() }
                    )
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(store.folders) { folder in
                            folderCard(folder)
                        }
                        addCard
                    }
                }
            }
            .padding(.horizontal, Echo.screenPadding)
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .background(EchoBackground())
        .echoBanner()
        .sheet(item: $sheet) { active in
            switch active.kind {
            case .prompt(let state):
                TextPromptSheet(state: state)
            case .share(let items):
                ShareSheet(items: items)
            case .move(let recording):
                FolderPickerSheet(recording: recording)
            case .export(let recording):
                ExportSheet(recording: recording)
            }
        }
        .confirmationDialog(
            "Xoá thư mục?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Xoá thư mục", role: .destructive) {
                if let folder = deleteTarget {
                    store.deleteFolder(folder)
                }
                deleteTarget = nil
            }
            Button("Huỷ", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("Các bản ghi bên trong vẫn được giữ, chỉ bỏ khỏi thư mục.")
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("SẮP XẾP")
                    .font(.echo(10, .bold))
                    .tracking(2.6)
                    .foregroundStyle(Echo.accent)
                Text("Thư mục")
                    .font(.echo(32, .bold))
                    .foregroundStyle(Echo.text)
            }
            Spacer()
            Button {
                Haptics.tap()
                createFolder()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Echo.ink)
                    .frame(width: 38, height: 38)
                    .background(Echo.gradient, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
    }

    private var allCard: some View {
        Button {
            Haptics.tap()
            onOpenAll()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Echo.accent.opacity(0.12))
                        .frame(width: 46, height: 46)
                    Image(systemName: "waveform")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Echo.accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tất cả bản ghi")
                        .font(.echo(15, .semibold))
                        .foregroundStyle(Echo.text)
                    Text("\(store.recordings.count) tệp · \(Fmt.humanDuration(store.totalDuration)) · \(Fmt.bytes(store.storageBytes()))")
                        .font(.echo(11.5))
                        .foregroundStyle(Echo.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Echo.muted)
            }
            .padding(14)
            .background(Echo.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Echo.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func folderCard(_ folder: Folder) -> some View {
        let items = store.recordings.filter { $0.folderID == folder.id }
        let duration = items.reduce(0) { $0 + $1.duration }

        return ZStack(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                onOpen(folder.id)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Echo.accent.opacity(0.10))
                            .frame(width: 38, height: 38)
                        Image(systemName: "folder.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Echo.accent)
                    }

                    Spacer(minLength: 0)

                    Text(folder.name)
                        .font(.echo(15, .semibold))
                        .foregroundStyle(Echo.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text("\(items.count) bản ghi · \(Fmt.humanDuration(duration))")
                        .font(.echo(10.5))
                        .foregroundStyle(Echo.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, minHeight: 128, alignment: .leading)
                .padding(14)
                .background(Echo.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Echo.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    rename(folder)
                } label: { Label("Đổi tên", systemImage: "pencil") }
                Button(role: .destructive) {
                    deleteTarget = folder
                } label: { Label("Xoá thư mục", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Echo.muted)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .padding(8)
        }
    }

    private var addCard: some View {
        Button {
            Haptics.tap()
            createFolder()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Echo.accent)
                    .frame(width: 38, height: 38)
                    .background(Echo.accent.opacity(0.10), in: Circle())
                Text("Thư mục mới")
                    .font(.echo(12.5, .semibold))
                    .foregroundStyle(Echo.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 128)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Echo.surface.opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    .foregroundStyle(Echo.border)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func createFolder() {
        sheet = ActiveSheet(kind: .prompt(PromptState(
            title: "Thư mục mới",
            placeholder: "Tên thư mục",
            confirmTitle: "Tạo"
        ) { name in
            store.createFolder(name: name)
        }))
    }

    private func rename(_ folder: Folder) {
        sheet = ActiveSheet(kind: .prompt(PromptState(
            title: "Đổi tên thư mục",
            initialText: folder.name,
            confirmTitle: "Lưu"
        ) { name in
            store.renameFolder(folder, to: name)
        }))
    }
}
