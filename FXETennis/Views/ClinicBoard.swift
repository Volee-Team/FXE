//
//  ClinicBoard.swift
//  FXETennis
//
//  One message on a clinic's board, its photos, and one photo full screen.
//  The same card for a player (ClinicDetailView) and a pro (here, and there).
//

import SwiftUI

/// Tara's words, the photos under them, when she sent it, and whatever the
/// page adds below (a player's Reply).
struct ClinicMessageCard<Below: View>: View {
    let message: ClinicMessage
    @ViewBuilder let below: () -> Below
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var open: OpenPhoto?

    private struct OpenPhoto: Identifiable { let id: String }

    /// A path twice on one message (the server refuses it) is drawn once.
    private var paths: [String] {
        var seen = Set<String>()
        return message.photoPaths.filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(message.body).brandFont(.body).foregroundStyle(Brand.textPrimary)
            if !paths.isEmpty { photos }
            Text(message.sentAt.formatted(.dateTime.month().day().hour().minute()))
                .brandFont(.caption).foregroundStyle(Brand.textSecondary)
            below()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Brand.Spacing.sm)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
        .fullScreenCover(item: $open) { ClinicPhotoScreen(path: $0.id) }
    }

    /// One across the card; two to a row when there are more, and one again
    /// at the largest text sizes, where a tile's words need the width.
    private var photos: some View {
        let alone = paths.count == 1 || typeSize.isAccessibilitySize
        let shape = Color.clear.aspectRatio(alone ? 4.0 / 3 : 1, contentMode: .fit)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Brand.Spacing.xs, alignment: .top), count: alone ? 1 : 2),
                         spacing: Brand.Spacing.xs) {
            ForEach(paths, id: \.self) { path in
                // The same shape before and after it loads, so nothing under
                // it moves; only its words, at large text, may be taller.
                ZStack {
                    shape
                    ClinicPhotoView(path: path, longSide: 1000) { image in
                        Button { open = OpenPhoto(id: path) } label: {
                            shape
                                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                                .clipped()
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo from \(Club.coach)")
                        .accessibilityIdentifier("clinic.photo")
                    }
                }
                .background(Brand.surface)
                .clipShape(RoundedRectangle(cornerRadius: Brand.Radius.sm))
            }
        }
        .padding(.vertical, Brand.Spacing.xs)
    }
}

extension ClinicMessageCard where Below == EmptyView {
    init(message: ClinicMessage) { self.init(message: message) { EmptyView() } }
}

/// What a photo is right now.
enum PhotoState {
    case loading, image(UIImage), removed, failed

    /// Reads and decodes one, off the main actor. Nil when the page that
    /// asked has gone: nothing to say, and it asks again when it is back.
    static func read(longSide: Int, _ bytes: @escaping @Sendable () async throws -> Data) async -> PhotoState? {
        do {
            let data = try await bytes()
            guard let image = await Task.detached(priority: .userInitiated, operation: {
                ClinicPhoto.image(from: data, longSide: longSide).map { UIImage(cgImage: $0) }
            }).value else { return .failed }
            return .image(image)
        } catch {
            if RequestFailure(error) == .cancelled { return nil }
            return ClinicPhotoRepository.isRemoved(error) ? .removed : .failed
        }
    }
}

/// One photo from the board: loading, shown, removed, or failed with Try again.
struct ClinicPhotoView<Picture: View>: View {
    let path: String
    let longSide: Int
    var ink = Brand.textSecondary
    @ViewBuilder let picture: (UIImage) -> Picture
    @State private var state = PhotoState.loading
    @State private var tries = 0

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView().tint(ink)
            case .image(let image):
                picture(image)
            case .removed:
                line("Photo removed")
            case .failed:
                VStack(spacing: 0) {
                    line("Couldn't load this photo.")
                    Button { state = .loading; tries += 1 } label: {
                        Text("Try again")
                            .brandFont(.subheadline)
                            .underline()
                            .foregroundStyle(ink)
                            .frame(minWidth: Brand.Layout.minTapTarget, minHeight: Brand.Layout.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("clinic.photo.retry")
                }
            }
        }
        .task(id: tries) {
            if case .image = state { return }
            let path = path
            if let now = await PhotoState.read(longSide: longSide, { try await ClinicPhotoRepository.photo(path) }) { state = now }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .brandFont(.caption)
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Brand.Spacing.xs)
    }
}

/// One photo over the whole screen: pinch or double-tap to look closer.
struct ClinicPhotoScreen: View {
    let path: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ClinicPhotoView(path: path, longSide: ClinicPhoto.longSide, ink: Brand.textOnNavy) { image in
            ZoomingImage(image: image).ignoresSafeArea()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Text("Done")
                    .brandFont(.button)
                    .foregroundStyle(Brand.textOnNavy)
                    .padding(.horizontal, Brand.Spacing.md)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    // Readable over a white photo too.
                    .background(Capsule().fill(Color.black.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Brand.Spacing.md)
            .accessibilityIdentifier("clinic.photo.done")
        }
    }
}

/// UIScrollView's own zoom: SwiftUI has no pinch that keeps the point under
/// the fingers and then lets the photo be dragged.
private struct ZoomingImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomView { ZoomView(image: image) }
    func updateUIView(_ view: ZoomView, context: Context) {}

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        private let picture: UIImageView
        private var fitted = CGSize.zero

        init(image: UIImage) {
            picture = UIImageView(image: image)
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            picture.isAccessibilityElement = true
            picture.accessibilityTraits = .image
            picture.accessibilityLabel = "Photo from \(Club.coach)"
            picture.accessibilityIdentifier = "clinic.photo.full"
            addSubview(picture)
            let twice = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
            twice.numberOfTapsRequired = 2
            addGestureRecognizer(twice)
        }
        required init?(coder: NSCoder) { nil }

        /// Whole on the screen at first and after a turn, in the middle always.
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != fitted, bounds.width > 0, bounds.height > 0, let size = picture.image?.size {
                fitted = bounds.size
                zoomScale = 1
                let fit = min(bounds.width / size.width, bounds.height / size.height)
                picture.frame = CGRect(origin: .zero, size: CGSize(width: size.width * fit, height: size.height * fit))
                contentSize = picture.frame.size
            }
            picture.frame.origin = CGPoint(x: max(0, (bounds.width - picture.frame.width) / 2),
                                           y: max(0, (bounds.height - picture.frame.height) / 2))
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
            guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
            let point = tap.location(in: picture), side = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - side.width / 2, y: point.y - side.height / 2, width: side.width, height: side.height), animated: true)
        }
    }
}

/// A clinic's board for a pro, from their week (John, 2026-12-01: "make a
/// message board for the pros. also let them see photos").
struct ProBoardSheet: View {
    let clinicId: UUID
    let clinicName: String
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [ClinicMessage]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                    Text(clinicName)
                        .brandFont(.headline)
                        .foregroundStyle(Brand.navy)
                    if let error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    }
                    if let messages {
                        if messages.isEmpty {
                            Text("No messages yet.")
                                .brandFont(.body)
                                .foregroundStyle(Brand.textSecondary)
                        }
                        ForEach(messages) { ClinicMessageCard(message: $0) }
                    } else if error == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .background(Brand.surfaceGradient.ignoresSafeArea())
            .crispTopEdge()
            .navyTitle("Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .task { await load() }
            .refreshable { await load() }
        }
    }

    private func load() async {
        do {
            messages = try await ProRepository.messages(clinic: clinicId)
            error = nil
        } catch {
            let failure = RequestFailure(error)
            if failure != .cancelled { self.error = failure.line ?? "Couldn't load everything." }
        }
    }
}
