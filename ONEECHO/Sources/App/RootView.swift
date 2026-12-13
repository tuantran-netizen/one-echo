import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case library, folders, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: return "Thư viện"
        case .folders: return "Thư mục"
        case .settings: return "Cài đặt"
        }
    }

    var icon: String {
        switch self {
        case .library: return "waveform"
        case .folders: return "folder.fill"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var player = AudioPlayer()

    @AppStorage(Prefs.hasOnboarded) private var hasOnboarded = false

    /// One presentation slot: two `.fullScreenCover` modifiers on the same view
    /// collide on iOS 16, so both screens route through this enum.
    private enum Cover: String, Identifiable {
        case recorder, onboarding
        var id: String { rawValue }
    }

    @State private var tab: AppTab = .library
    @State private var filter: LibraryFilter = .all
    @State private var selectedID: UUID?
    @State private var cover: Cover?

    private var recorderPresented: Binding<Bool> {
        Binding(
            get: { cover == .recorder },
            set: { presented in
                if presented {
                    cover = .recorder
                } else if cover == .recorder {
                    cover = nil
                }
            }
        )
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case .library:
                    LibraryView(
                        player: player,
                        showRecorder: recorderPresented,
                        filter: $filter,
                        selectedID: $selectedID
                    )
                case .folders:
                    FoldersView(
                        onOpen: { id in
                            filter = .folder(id)
                            tab = .library
                        },
                        onOpenAll: {
                            filter = .all
                            tab = .library
                        }
                    )
                case .settings:
                    SettingsView()
                }
            }
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: selectedID == nil ? 104 : 0)
            }

            if selectedID == nil {
                VStack(spacing: 10) {
                    if let id = player.recordingID, let recording = store.recording(with: id) {
                        MiniPlayerBar(recording: recording, player: player) {
                            selectedID = id
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    EchoTabBar(selection: $tab)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 2)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.recordingID)
            }
        }
        .fullScreenCover(item: $cover) { active in
            switch active {
            case .recorder:
                RecorderView(recorder: recorder)
            case .onboarding:
                OnboardingView {
                    hasOnboarded = true
                    cover = nil
                }
            }
        }
        .onAppear {
            Haptics.enabled = UserDefaults.standard.object(forKey: Prefs.haptics) as? Bool ?? true
            if !hasOnboarded {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    cover = .onboarding
                }
            }
        }
        .onChange(of: cover) { active in
            if active == .recorder { player.pause() }
        }
        .onChange(of: tab) { _ in
            if tab != .library { selectedID = nil }
        }
    }
}

struct EchoTabBar: View {
    @Binding var selection: AppTab
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 3) {
            ForEach(AppTab.allCases) { item in
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        selection = item
                    }
                    Haptics.selection()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.system(size: 15, weight: .semibold))
                        if selection == item {
                            Text(item.title)
                                .font(.echo(12.5, .semibold))
                        }
                    }
                    .foregroundStyle(selection == item ? Echo.text : Echo.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background {
                        if selection == item {
                            Capsule()
                                .fill(Echo.surface2)
                                .matchedGeometryEffect(id: "tabHighlight", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Echo.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 10)
    }
}

struct MiniPlayerBar: View {
    let recording: Recording
    @ObservedObject var player: AudioPlayer
    var onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                player.toggle(recording)
            } label: {
                ZStack {
                    Circle()
                        .fill(Echo.gradient)
                        .frame(width: 38, height: 38)
                    Image(systemName: player.isPlaying(recording.id) ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Echo.ink)
                        .offset(x: player.isPlaying(recording.id) ? 0 : 1)
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                Text(recording.title)
                    .font(.echo(13, .semibold))
                    .foregroundStyle(Echo.text)
                    .lineLimit(1)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Echo.surface2)
                        Capsule()
                            .fill(Echo.gradient)
                            .frame(width: max(2, geometry.size.width * CGFloat(player.progress)))
                    }
                }
                .frame(height: 3)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)

            Text(Fmt.duration(recording.duration))
                .font(.numeral(11, .medium))
                .foregroundStyle(Echo.muted)

            Button {
                player.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Echo.muted)
                    .frame(width: 26, height: 26)
                    .background(Echo.surface2, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Echo.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
    }
}
