// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import SwiftUI
import UniformTypeIdentifiers

struct MusicCard: View {
    let track: NowPlaying
    let music: MusicMonitor

    private var appIcon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.appBundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path(percentEncoded: false)) }
    }

    var body: some View {
        HStack(spacing: 8) {
            if let appIcon {
                Image(nsImage: appIcon).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
            } else {
                Image(systemName: "music.note").font(.system(size: 18, weight: .semibold)).foregroundStyle(.pink)
                    .frame(width: 36, height: 36)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.system(size: 12, weight: .semibold))
                if let artist = track.artist {
                    Text(artist).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0) {
                button(tr("Bài trước", "Previous track"), "backward.fill", .previous)
                button(track.isPlaying ? tr("Tạm dừng", "Pause") : tr("Phát", "Play"), track.isPlaying ? "pause.fill" : "play.fill", .togglePlay)
                button(tr("Bài sau", "Next track"), "forward.fill", .next)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .tintedCard(.pink, strength: 0.2)
    }

    private func button(_ label: String, _ symbol: String, _ command: MusicMonitor.Command) -> some View {
        Button { music.perform(command) } label: {
            Image(systemName: symbol)
                .font(.system(size: command == .togglePlay ? 17 : 12))
                .frame(width: 28, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ShelfView: View {
    let model: AppModel
    @State private var isTargeted = false

    private var urls: [URL] { model.shelf.items.map(\.url) }

    var body: some View {
        HStack(spacing: 8) {
            if model.shelf.items.isEmpty {
                Label(tr("Thả tệp vào đây", "Drop files here"), systemImage: "tray.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(model.shelf.items) { item in
                            ShelfItemView(item: item) { model.removeFromShelf(item.id) }
                        }
                    }
                }
                .scrollIndicators(.never)
                VStack(spacing: 0) {
                    action(tr("Gửi qua AirDrop", "Send with AirDrop"), "square.and.arrow.up") {
                        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
                    }
                    action(tr("Dọn khay (không xoá tệp)", "Empty shelf (files are kept)"), "xmark") { model.clearShelf() }
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.primary.opacity(isTargeted ? 0.16 : 0.04), in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(isTargeted ? 0.7 : 0.25), style: .init(lineWidth: 1, dash: [5, 4]))
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: accept)
    }

    private func accept(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in model.addToShelf([url]) }
            }
        }
        return !providers.isEmpty
    }

    private func action(_ label: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct ShelfItemView: View {
    let item: Shelf.Item
    let remove: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path(percentEncoded: false)))
                .resizable()
                .frame(width: 32, height: 32)
            Text(item.url.lastPathComponent)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: 70)
        .contentShape(.rect)
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .contextMenu {
            Button(tr("Mở", "Open")) { NSWorkspace.shared.open(item.url) }
            Button(tr("Hiện trong Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button(tr("Bỏ khỏi khay", "Remove from shelf"), action: remove)
        }
        .help(item.url.lastPathComponent)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { NSWorkspace.shared.open(item.url) }
    }
}
