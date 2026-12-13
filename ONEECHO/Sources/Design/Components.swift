import SwiftUI
import UIKit

// MARK: - Background

struct EchoBackground: View {
    var body: some View {
        ZStack {
            Echo.bg
            RadialGradient(
                colors: [Echo.accent.opacity(0.14), Echo.accent.opacity(0)],
                center: UnitPoint(x: 0.92, y: -0.05),
                startRadius: 0,
                endRadius: 520
            )
            RadialGradient(
                colors: [Echo.cyan.opacity(0.10), Echo.cyan.opacity(0)],
                center: UnitPoint(x: 0.05, y: 1.02),
                startRadius: 0,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Card

struct EchoCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(padding: CGFloat = 18, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Echo.radius, style: .continuous)
                    .fill(Echo.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Echo.radius, style: .continuous)
                    .strokeBorder(Echo.border, lineWidth: 1)
            )
    }
}

// MARK: - Buttons

struct PrimaryButton: View {
    var title: String
    var systemImage: String?
    var isLoading: Bool
    var action: () -> Void

    init(_ title: String, systemImage: String? = nil, isLoading: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().tint(Echo.ink)
                } else if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 15, weight: .bold))
                }
                Text(title).font(.echo(16, .semibold))
            }
            .foregroundStyle(Echo.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Echo.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isLoading ? 0.75 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
}

struct SecondaryButton: View {
    var title: String
    var systemImage: String?
    var destructive: Bool
    var action: () -> Void

    init(_ title: String, systemImage: String? = nil, destructive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.destructive = destructive
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 7) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 14, weight: .semibold))
                }
                Text(title).font(.echo(15, .semibold))
            }
            .foregroundStyle(destructive ? Echo.danger : Echo.text)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Echo.surface2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct CircleIcon: View {
    var systemName: String
    var size: CGFloat = 44
    var tint: Color = Echo.text
    var background: Color = Echo.surface2
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(background, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Chip

struct EchoChip: View {
    var title: String
    var icon: String?
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                }
                Text(title).font(.echo(13, .semibold))
            }
            .foregroundStyle(isSelected ? Echo.ink : Echo.muted)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(isSelected ? AnyShapeStyle(Echo.gradient) : AnyShapeStyle(Echo.surface2))
            )
            .overlay(
                Capsule().strokeBorder(isSelected ? Color.clear : Echo.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Segmented control

struct EchoSegmented<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        selection = option
                    }
                    Haptics.selection()
                } label: {
                    Text(title(option))
                        .font(.echo(14, .semibold))
                        .foregroundStyle(selection == option ? Echo.text : Echo.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if selection == option {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Echo.surface)
                                    .matchedGeometryEffect(id: "segment", in: namespace)
                                    .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Echo.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    var icon: String
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Echo.accent.opacity(0.10))
                    .frame(width: 92, height: 92)
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Echo.accent)
            }
            VStack(spacing: 6) {
                Text(title)
                    .font(.echo(19, .semibold))
                    .foregroundStyle(Echo.text)
                Text(message)
                    .font(.echo(14))
                    .foregroundStyle(Echo.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            if let actionTitle, let action {
                Button {
                    Haptics.tap()
                    action()
                } label: {
                    Text(actionTitle)
                        .font(.echo(14, .semibold))
                        .foregroundStyle(Echo.ink)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(Echo.gradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 34)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Banner

struct EchoBanner: View {
    var message: String
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Echo.warning)
                .font(.system(size: 15))
            Text(message)
                .font(.echo(13))
                .foregroundStyle(Echo.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Echo.muted)
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Echo.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Echo.border, lineWidth: 1)
        )
    }
}

// MARK: - Banner overlay

/// Screens that present modals still need the store banner somewhere visible,
/// since the library's inline banner sits behind the presentation.
struct EchoBannerOverlay: ViewModifier {
    @EnvironmentObject private var store: LibraryStore

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let banner = store.banner {
                    EchoBanner(message: banner) { store.dismissBanner() }
                        .padding(.horizontal, Echo.screenPadding)
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.9), value: store.banner)
    }
}

extension View {
    func echoBanner() -> some View { modifier(EchoBannerOverlay()) }
}

// MARK: - Share
struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Section header

struct SectionLabel: View {
    var title: String
    var trailing: String?

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.echo(11, .bold))
                .tracking(1.2)
                .foregroundStyle(Echo.muted)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.echo(11, .semibold))
                    .foregroundStyle(Echo.muted)
            }
        }
    }
}
