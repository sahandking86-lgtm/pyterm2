import SwiftUI
import AVKit
import CryptoKit
import UniformTypeIdentifiers

struct Opened: Identifiable { let id: Int }

// MARK: - Gallery (photo mode)
struct GalleryView: View {
    let items: [Node]
    let onOpen: (Int) -> Void
    @Environment(\.horizontalSizeClass) private var hSize

    private var cols: [GridItem] {
        [GridItem(.adaptive(minimum: hSize == .regular ? 190 : 108), spacing: 8)]
    }

    var body: some View {
        LazyVGrid(columns: cols, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, n in
                tile(i, n)
            }
        }
    }

    private func tile(_ i: Int, _ n: Node) -> some View {
        ThumbCell(node: n)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { onOpen(i) }
    }
}

struct ThumbCell: View {
    @EnvironmentObject var store: VaultStore
    let node: Node
    @State private var img: UIImage?

    private var videoBadge: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(6)
    }

    var body: some View {
        Color(white: 0.13)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: node.kind == .video ? "video" : "photo").foregroundStyle(.gray)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if node.kind == .video { videoBadge }
            }
            .clipped()
            .task { img = await store.thumbnail(for: node) }
    }
}

// MARK: - Full-screen pager
struct MediaPager: View {
    let items: [Node]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        items.indices.contains(index) ? items[index].name : ""
    }

    private var pages: some View {
        TabView(selection: $index) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, n in
                MediaPage(node: n, active: i == index).tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.footnote.weight(.semibold)).lineLimit(1)
            Text("\(index + 1) of \(items.count)").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
        }
    }

    private var topBar: some View {
        HStack {
            caption
            Spacer()
            closeButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            pages
            topBar
        }
    }
}

struct MediaPage: View {
    @EnvironmentObject var store: VaultStore
    let node: Node
    let active: Bool
    @State private var image: UIImage?
    @State private var video: VideoSource?

    var body: some View {
        Group {
            if node.kind == .image {
                if let image { ZoomableImage(image: image) } else { ProgressView().tint(.white) }
            } else if let video {
                VideoPlayer(player: video.player)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: active) {
            if active {
                if node.kind == .image {
                    if image == nil { image = await store.fullImage(node) }
                } else {
                    if video == nil { video = store.videoSource(node) }
                    video?.player.play()
                }
            } else {
                video?.player.pause()
                image = nil          // free memory for pages you swiped away from
            }
        }
        .onDisappear { video?.player.pause() }
    }
}

struct ZoomableImage: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                DragGesture()
                    .onChanged { offset = CGSize(width: lastOffset.width + $0.translation.width,
                                                 height: lastOffset.height + $0.translation.height) }
                    .onEnded { _ in lastOffset = offset },
                including: scale > 1 ? .all : .subviews)   // pan only when zoomed, so paging still works
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { scale = max(1, base * $0.magnification) }
                    .onEnded { _ in
                        if scale < 1.05 { reset() } else { base = scale }
                    })
            .onTapGesture(count: 2) {
                withAnimation { if scale > 1 { reset() } else { scale = 2.5; base = 2.5 } }
            }
    }

    private func reset() {
        scale = 1; base = 1; offset = .zero; lastOffset = .zero
    }
}

// MARK: - Encrypted video playback (decrypts on the fly, nothing plaintext on disk)
final class VideoSource: NSObject, AVAssetResourceLoaderDelegate {
    let player = AVPlayer()
    private let reader: BlobReader
    private let size: Int64
    private let uti: String
    private let queue = DispatchQueue(label: "vault.video")

    init?(node: Node, key: SymmetricKey) {
        guard let r = try? BlobReader(url: Paths.blob(node.id.uuidString), id: node.id,
                                      key: key, plainSize: node.size) else { return nil }
        reader = r
        size = node.size
        let e = node.ext.lowercased()
        uti = e == "mov" ? "com.apple.quicktime-movie"
                         : (UTType(filenameExtension: e)?.identifier ?? "public.mpeg-4")
        super.init()
        let fileExt = e.isEmpty ? "mp4" : e
        let url = URL(string: "vault://video/\(node.id.uuidString).\(fileExt)")!
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
    }

    deinit { player.pause() }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        queue.async { self.serve(loadingRequest) }
        return true
    }

    private func serve(_ req: AVAssetResourceLoadingRequest) {
        if let info = req.contentInformationRequest {
            info.contentType = uti
            info.contentLength = size
            info.isByteRangeAccessSupported = true
        }
        if let dr = req.dataRequest {
            var offset = dr.requestedOffset
            var end: Int64
            if dr.requestsAllDataToEndOfResource {
                end = min(size, offset + 24 * 1024 * 1024)   // serve in windows; player asks for more
            } else {
                end = min(size, offset + Int64(dr.requestedLength))
            }
            while offset < end {
                if req.isCancelled { return }
                let n = Int(min(Int64(1 << 20), end - offset))
                guard let d = try? reader.read(offset: offset, length: n), !d.isEmpty else {
                    req.finishLoading(with: NSError(domain: "vault", code: 1))
                    return
                }
                dr.respond(with: d)
                offset += Int64(d.count)
            }
        }
        req.finishLoading()
    }
}
