import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct SpaceIconView: View {
    @Environment(AppState.self) private var appState
    @State private var loadedLogo: LoadedLogo?

    let space: DocmostSpace
    let size: CGFloat

    var body: some View {
        Group {
            if let shownImage {
                Image(spaceIconPlatformImage: shownImage)
                    .resizable()
                    .scaledToFill()
            } else {
                SpaceIconFallbackView(initial: initial)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: logoURL) {
            await loadLogoImage(from: logoURL)
        }
    }

    init(space: DocmostSpace, size: CGFloat = 28) {
        self.space = space
        self.size = size
    }

    private var logoURL: URL? {
        SpaceLogoURL.url(logo: space.logo, serverURLString: appState.serverURLString)
    }

    private var initial: String {
        String(space.name.prefix(1)).uppercased()
    }

    private var shownImage: SpaceIconPlatformImage? {
        guard let logoURL else { return nil }
        if let loadedLogo, loadedLogo.url == logoURL {
            return loadedLogo.image
        }
        return SpaceIconCache.shared.image(for: logoURL, sessionGeneration: appState.sessionGeneration)
    }

    private func loadLogoImage(from url: URL?) async {
        guard let url else { return }
        let sessionGeneration = appState.sessionGeneration
        if let image = SpaceIconCache.shared.image(for: url, sessionGeneration: sessionGeneration) {
            loadedLogo = LoadedLogo(url: url, image: image)
            return
        }

        guard let data = try? await appState.loadAuthenticatedImageData(from: url),
              let image = SpaceIconPlatformImage(data: data) else { return }
        SpaceIconCache.shared.store(image, for: url, sessionGeneration: sessionGeneration)
        guard Task.isCancelled == false else { return }
        loadedLogo = LoadedLogo(url: url, image: image)
    }
}

private struct LoadedLogo {
    let url: URL
    let image: SpaceIconPlatformImage
}

/// Decoded logos, so a space row that appears again shows its logo at once. Entries belong to the session that
/// loaded them, because another account may not be allowed to see them.
@MainActor
private final class SpaceIconCache {
    static let shared = SpaceIconCache()

    private let images = NSCache<NSString, SpaceIconPlatformImage>()

    private init() {
        images.countLimit = 200
    }

    func image(for url: URL, sessionGeneration: Int) -> SpaceIconPlatformImage? {
        images.object(forKey: key(for: url, sessionGeneration: sessionGeneration))
    }

    func store(_ image: SpaceIconPlatformImage, for url: URL, sessionGeneration: Int) {
        images.setObject(image, forKey: key(for: url, sessionGeneration: sessionGeneration))
    }

    private func key(for url: URL, sessionGeneration: Int) -> NSString {
        "\(sessionGeneration)|\(url.absoluteString)" as NSString
    }
}

private struct SpaceIconFallbackView: View {
    let initial: String

    var body: some View {
        ZStack {
            DocmostlyTheme.primary.opacity(0.12)
            Text(initial)
                .font(.caption)
                .bold()
                .foregroundStyle(DocmostlyTheme.primary)
        }
    }
}

#if os(macOS)
private typealias SpaceIconPlatformImage = NSImage

private extension Image {
    init(spaceIconPlatformImage: SpaceIconPlatformImage) {
        self.init(nsImage: spaceIconPlatformImage)
    }
}
#else
private typealias SpaceIconPlatformImage = UIImage

private extension Image {
    init(spaceIconPlatformImage: SpaceIconPlatformImage) {
        self.init(uiImage: spaceIconPlatformImage)
    }
}
#endif
