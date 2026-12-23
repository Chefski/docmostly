import SwiftUI

struct NativeEditorImageBlockView: View {
    let blockID: UUID
    let media: NativeEditorMediaBlock
    let serverURLString: String?
    let actions: NativeEditorRichBlockEditingActions?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if let sourceURL {
                    NativeEditorMediaWidthLayout(width: media.width) {
                        NativeEditorRemoteImageView(url: sourceURL, accessibilityLabel: accessibilityLabel)
                            // Another image starts loading from scratch, and never shows the previous one.
                            .id(sourceURL)
                    }
                    .clipShape(.rect(cornerRadius: 8))
                } else {
                    NativeEditorUnavailableImageView()
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlignment)

            if let actions {
                NativeEditorMediaBlockEditor(blockID: blockID, media: media, actions: actions)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        guard let alternativeText = media.alternativeText, alternativeText.isEmpty == false else { return "Image" }
        return alternativeText
    }

    private var sourceURL: URL? {
        NativeEditorWebURLPolicy.documentResourceURL(
            from: media.source,
            serverURLString: serverURLString
        )
    }

    private var frameAlignment: Alignment {
        switch media.alignment {
        case "left": .leading
        case "right": .trailing
        default: .center
        }
    }
}

/// An image from the signed-in server, decoded for the width it is shown at.
private struct NativeEditorRemoteImageView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var hasFailed = false
    @State private var displayWidth: CGFloat?

    let url: URL
    let accessibilityLabel: String

    var body: some View {
        Group {
            if let image {
                Image(image, scale: displayScale, label: Text(accessibilityLabel))
                    .resizable()
                    .scaledToFit()
            } else if hasFailed {
                NativeEditorUnavailableImageView()
            } else {
                ProgressView("Loading image")
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
            displayWidth = width
        }
        .task(id: request) {
            await load()
        }
    }

    private var request: NativeEditorImageRequest? {
        guard let displayWidth, displayWidth > 0 else { return nil }
        return NativeEditorImageRequest(url: url, displayWidth: displayWidth, displayScale: displayScale)
    }

    private func load() async {
        guard let request else { return }
        do {
            image = try await appState.loadEditorImage(request)
        } catch {
            guard Task.isCancelled == false, AppState.isCancellation(error) == false else { return }
            // Keep a smaller version on screen when only a sharper one fails to load.
            hasFailed = true
        }
    }
}

private struct NativeEditorUnavailableImageView: View {
    var body: some View {
        Label("Image unavailable", systemImage: "photo")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(.quaternary.opacity(0.12), in: .rect(cornerRadius: 8))
    }
}
