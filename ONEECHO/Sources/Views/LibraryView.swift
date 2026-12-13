import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @ObservedObject var player: AudioPlayer
    @Binding var showRecorder: Bool
    @Binding var filter: LibraryFilter
    @Binding var selectedID: UUID?

    @AppStorage(Prefs.sortOption) private var sortRaw = SortOption.newest.rawValue
    @State private var query = ""
    @State private var sheet: ActiveSheet?
    @State private var showImporter = false
    @State private var importing = false
    @State private var deleteTarget: Recording?

    private var sort: SortOption { SortOption(rawValue: sortRaw) ?? .newest }

    private var items: [Recording] {
        store.filtered(query: query, filter: filter, sort: sort)
    }

    private var screenTitle: String {
        switch filter {
        case .all: return "Thư viện"
        case .favorites: return "Yêu thích"
        case .folder(let id): return store.folder(with: id)?.name ?? "Thư mục"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    header
                    if let banner = store.banner {
                        EchoBanner(message: banner) { store.dismissBanner() }
                    }
                    recordHero
                    searchField
                    chipsRow
                    listContent
                    footer
                }
                .padding(.horizontal, Echo.screenPadding)
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .background(EchoBackground())
            .navigationDestination(isPresented: Binding(
                get: { selectedID != nil },
                set: { if !$0 { selectedID = nil } }
            )) {
                if let id = selectedID {
                    DetailView(id: id, player: player)
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .sheet(item: $sheet) { active in
                switch active.kind {
                case .share(let items):
                    ShareSheet(items: items)
                case .prompt(let state):
                    TextPromptSheet(state: state)
                case .move(let recording):
                    FolderPickerSheet(recording: recording)
                case .export(let recording):
                    ExportSheet(recording: recording)
                }
            }
            .confirmationDialog(
                "Xoá bản ghi?",
                isPresented: Binding(
                    get: { deleteTarget != nil },
                    set: { if !$0 { deleteTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Xoá", role: .destructive) {
                    if let target = deleteTarget {
                        player.stop()
                        store.delete(target)
                    }
                    deleteTarget = nil
                }
                Button("Huỷ", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("Tệp âm thanh và văn bản sẽ bị xoá khỏi thiết bị.")
            }
        }
        .tint(Echo.accent)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ONE ECHO")
                    .font(.echo(10, .bold))
                    .tracking(2.6)
                    .foregroundStyle(Echo.accent)
                Text(screenTitle)
                    .font(.echo(32, .bold))
                    .foregroundStyle(Echo.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer()
            Menu {
                ForEach(SortOption.allCases) { option in
                    Button {
                        sortRaw = option.rawValue
                        Haptics.selection()
                    } label: {
                        if option == sort {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
                Divider()
                Button { showImporter = true } label: { Label("Nhập tệp âm thanh", systemImage: "tray.and.arrow.down") }
                Button { createFolder() } label: { Label("Thư mục mới", systemImage: "folder.badge.plus") }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .bold))
                    Text(sort.title)
                        .font(.echo(12, .semibold))
                }
                .foregroundStyle(Echo.muted)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Echo.surface2, in: Capsule())
            }
            .padding(.top, 6)
        }
    }

    private var recordHero: some View {
        Button {
            Haptics.press()
            showRecorder = true
        } label: {
            ZStack(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Echo.accent.opacity(0.24), Echo.cyan.opacity(0.10), Echo.surface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                WaveformView(
                    peaks: WaveformView.placeholder,
                    progress: 0,
                    barColor: Echo.accent.opacity(0.16),
                    activeColor: Echo.accent.opacity(0.16)
                )
                .frame(height: 66)
                .padding(.horizontal, 8)
                .offset(y: 16)

                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ghi âm mới")
                            .font(.echo(21, .bold))
                            .foregroundStyle(Echo.text)
                        Text("Không giới hạn thời lượng · lưu trên máy")
                            .font(.echo(12))
                            .foregroundStyle(Echo.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 12)
                    ZStack {
                        Circle()
                            .fill(Echo.gradient)
                            .frame(width: 54, height: 54)
                            .shadow(color: Echo.accent.opacity(0.5), radius: 16, y: 6)
                        Image(systemName: "mic.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(Echo.ink)
                    }
                }
                .padding(18)
            }
            .frame(height: 112)
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Echo.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Echo.muted)
            TextField("Tìm theo tên hoặc văn bản", text: $query)
                .font(.echo(14))
                .foregroundStyle(Echo.text)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Echo.muted.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Echo.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Echo.border, lineWidth: 1)
        )
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                EchoChip(title: "Tất cả", icon: "waveform", isSelected: filter == .all) {
                    filter = .all
                }
                EchoChip(title: "Yêu thích", icon: "star.fill", isSelected: filter == .favorites) {
                    filter = .favorites
                }
                ForEach(store.folders) { folder in
                    EchoChip(
                        title: folder.name,
                        icon: "folder.fill",
                        isSelected: filter == .folder(folder.id)
                    ) {
                        filter = .folder(folder.id)
                    }
                }
                EchoChip(title: "Thư mục mới", icon: "plus", isSelected: false) {
                    createFolder()
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var listContent: some View {
        if items.isEmpty {
            emptyState
        } else {
            let sections = store.sections(for: items, sort: sort)
            ForEach(sections, id: \.title) { section in
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(title: section.title, trailing: "\(section.items.count) bản ghi")
                    ForEach(section.items) { recording in
                        row(for: recording)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        Group {
            if !query.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "Không tìm thấy",
                    message: "Không có bản ghi nào khớp với “\(query)”."
                )
            } else if filter == .favorites {
                EmptyStateView(
                    icon: "star",
                    title: "Chưa có yêu thích",
                    message: "Đánh dấu sao cho những bản ghi bạn muốn nghe lại."
                )
            } else {
                EmptyStateView(
                    icon: "waveform",
                    title: "Chưa có bản ghi nào",
                    message: "Nhấn để ghi âm buổi học, cuộc họp hoặc ghi chú nhanh. Văn bản được tạo ngay trên máy.",
                    actionTitle: "Ghi âm đầu tiên",
                    action: { showRecorder = true }
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var footer: some View {
        Group {
            if !store.recordings.isEmpty {
                HStack(spacing: 6) {
                    Text("\(store.recordings.count) bản ghi")
                    Text("·")
                    Text(Fmt.humanDuration(store.totalDuration))
                    Text("·")
                    Text(Fmt.bytes(store.storageBytes()))
                    if importing {
                        ProgressView().controlSize(.mini)
                    }
                }
                .font(.echo(11))
                .foregroundStyle(Echo.muted)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            }
        }
    }

    // MARK: - Actions

    private func row(for recording: Recording) -> some View {
        RecordingRow(
            recording: recording,
            folderName: store.folderName(for: recording.folderID),
            player: player,
            onOpen: { selectedID = recording.id },
            onFavorite: {
                Haptics.tap()
                store.toggleFavorite(recording)
            },
            onRename: {
                sheet = ActiveSheet(kind: .prompt(PromptState(
                    title: "Đổi tên bản ghi",
                    initialText: recording.title,
                    confirmTitle: "Lưu"
                ) { name in
                    store.rename(recording, to: name)
                }))
            },
            onMove: {
                sheet = ActiveSheet(kind: .move(recording))
            },
            onDuplicate: {
                Haptics.tap()
                store.duplicate(recording)
            },
            onShare: {
                sheet = ActiveSheet(kind: .share([recording.fileURL]))
            },
            onDelete: { deleteTarget = recording }
        )
    }

    private func createFolder() {
        sheet = ActiveSheet(kind: .prompt(PromptState(
            title: "Thư mục mới",
            placeholder: "Tên thư mục",
            confirmTitle: "Tạo"
        ) { name in
            if let folder = store.createFolder(name: name) {
                filter = .folder(folder.id)
            }
        }))
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importing = true
            Task { @MainActor in
                let record = await store.importAudio(from: url)
                importing = false
                if let record {
                    selectedID = record.id
                }
            }
        case .failure:
            store.banner = "Không mở được tệp đã chọn."
        }
    }
}
