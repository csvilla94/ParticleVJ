import AppKit
import SwiftUI

/// Left panel (M4.5): the clips folder, importing files into it, and downloading from a link.
struct ClipsPanel: View {
    @EnvironmentObject private var library: ClipLibrary
    @EnvironmentObject private var player: VideoPlayer
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Import…", action: chooseFiles)
                    .help("Copy clips or images into the clips folder")
                Spacer()
                Button { library.refresh(); NSWorkspace.shared.activateFileViewerSelecting([library.folder]) } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("Show the clips folder (\(library.folder.path))")
                .accessibilityLabel("Show clips folder")
            }

            if library.clips.isEmpty {
                Text("No clips yet. Import files or download from a link; they're kept in Movies › ParticleVJ.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(library.clips.prefix(30), id: \.self) { url in
                        Button { Task { await player.open(url) } } label: {
                            HStack {
                                Image(systemName: ClipLibrary.isMovie(url) ? "film" : "photo").foregroundStyle(.secondary)
                                Text(url.deletingPathExtension().lastPathComponent)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if library.repairing.contains(url) {
                                    Text("fixing length…").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .help("Play \(url.lastPathComponent)")
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                    }
                }
            }

            Divider()
            Text("Download from a link").font(.subheadline.weight(.semibold))
            HStack {
                TextField("https://…", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(startDownload)
                Button("Download", action: startDownload)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || library.ytDLP == nil)
            }
            Text(library.ytDLP == nil
                 ? "Needs yt-dlp. Install it in Terminal with: brew install yt-dlp, then reopen ParticleVJ."
                 : "Only for videos you have the rights to use. Downloads a video-only MP4 (H.264 or HEVC, up to 4K) into the clips folder; do it before a show.")
                .font(.caption).foregroundStyle(library.ytDLP == nil ? .orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(library.downloads) { d in
                DownloadRow(download: d)
            }
            if library.downloads.contains(where: { $0.state != .running && $0.state != .finishing }) {
                Button("Clear finished") { library.clearFinished() }.font(.caption)
            }
            if let error = library.lastError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { library.refresh() }
    }

    /// An open panel of its own: a second `.fileImporter` inside the Source panel (which has
    /// one for Open…) never presented, so Import did nothing (owner, 2026-11-12).
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Import"
        panel.message = "Choose clips or images to copy into Movies › ParticleVJ"
        panel.begin { response in
            if response == .OK { library.importFiles(panel.urls) }
        }
    }

    private func startDownload() {
        library.download(link)
        if library.lastError == nil { link = "" }
    }
}

private struct DownloadRow: View {
    let download: ClipLibrary.Download
    @EnvironmentObject private var library: ClipLibrary
    @EnvironmentObject private var player: VideoPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(download.title).lineLimit(1).truncationMode(.middle)
                Spacer()
                switch download.state {
                case .running:
                    Text("\(Int(download.progress * 100)) %").monospacedDigit().foregroundStyle(.secondary)
                    Button { library.cancel(download.id) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Cancel download")
                case .finishing:
                    Text("Finishing…").foregroundStyle(.secondary)
                        .help("Rewriting YouTube's streaming file into a normal MP4 so its full length plays")
                case .finished(let url):
                    Button("Play") { Task { await player.open(url) } }
                case .cancelled:
                    Text("Cancelled").foregroundStyle(.secondary)
                case .failed:
                    Text("Failed").foregroundStyle(.red)
                }
            }
            if download.state == .running {
                ProgressView(value: download.progress)
            }
            if case .failed(let message) = download.state {
                Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
    }
}
