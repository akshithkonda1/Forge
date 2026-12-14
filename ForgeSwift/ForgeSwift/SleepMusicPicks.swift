import Foundation
import MusicKit
import SwiftUI
import ForgeCore

// ============================================================
// MARK: - A playlist or album someone picked
// ============================================================

/// Apple Music the user chose for waking or falling asleep: a playlist or an
/// album, from their library or from the Apple Music catalog. Stored by id
/// and re-fetched at play time, so it follows edits to the playlist.
struct MusicPick: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case playlist
        case album
    }

    enum Source: String, Codable, Sendable {
        case library
        case catalog
    }

    var kind: Kind
    var source: Source
    /// `MusicItemID.rawValue`.
    var itemID: String
    var title: String
    var subtitle: String?
    var shuffle: Bool = false

    var id: String { "\(source.rawValue)-\(kind.rawValue)-\(itemID)" }

    var icon: String {
        kind == .playlist ? "music.note.list" : "square.stack"
    }

    var kindLabel: String {
        kind == .playlist ? "Playlist" : "Album"
    }
}

// ============================================================
// MARK: - Browsing
// ============================================================

/// Reads the user's library and searches the catalog. Library reads need
/// Music access only. Catalog search also needs MusicKit enabled for Forge's
/// App ID; when it is not, search says so instead of failing silently.
enum MusicPickBrowser {
    enum BrowseError: Error, Equatable {
        case noAccess
        case catalogUnavailable

        var message: String {
            switch self {
            case .noAccess:
                return "Forge needs access to Apple Music. Turn it on in Settings › Forge › Media & Apple Music."
            case .catalogUnavailable:
                return "Apple Music search isn't available right now. Your library playlists and albums still work."
            }
        }
    }

    static func requestAccess() async -> Bool {
        switch MusicAuthorization.currentStatus {
        case .authorized:
            return true
        case .notDetermined:
            return await MusicAuthorization.request() == .authorized
        default:
            return false
        }
    }

    static func libraryPlaylists() async throws -> [MusicPick] {
        guard await requestAccess() else { throw BrowseError.noAccess }
        let response = try await MusicLibraryRequest<Playlist>().response()
        return response.items.map { pick(playlist: $0, source: .library) }
    }

    static func libraryAlbums() async throws -> [MusicPick] {
        guard await requestAccess() else { throw BrowseError.noAccess }
        let response = try await MusicLibraryRequest<Album>().response()
        return response.items.map { pick(album: $0, source: .library) }
    }

    static func search(_ term: String) async throws -> [MusicPick] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard await requestAccess() else { throw BrowseError.noAccess }
        do {
            var request = MusicCatalogSearchRequest(term: trimmed, types: [Playlist.self, Album.self])
            request.limit = 20
            let response = try await request.response()
            let playlists = response.playlists.map { pick(playlist: $0, source: .catalog) }
            let albums = response.albums.map { pick(album: $0, source: .catalog) }
            return playlists + albums
        } catch {
            throw BrowseError.catalogUnavailable
        }
    }

    static func pick(playlist: Playlist, source: MusicPick.Source) -> MusicPick {
        MusicPick(
            kind: .playlist,
            source: source,
            itemID: playlist.id.rawValue,
            title: playlist.name,
            subtitle: playlist.curatorName
        )
    }

    static func pick(album: Album, source: MusicPick.Source) -> MusicPick {
        MusicPick(
            kind: .album,
            source: source,
            itemID: album.id.rawValue,
            title: album.title,
            subtitle: album.artistName
        )
    }
}

// ============================================================
// MARK: - Playing
// ============================================================

/// Plays a `MusicPick` with MusicKit's in-app player. Any failure (no
/// access, no subscription, offline, a deleted playlist) returns false, so
/// the caller can fall back to Forge's own sound.
@MainActor
final class ForgeMusicPlayback {
    static let shared = ForgeMusicPlayback()
    private(set) var current: MusicPick?

    private init() {}

    var isPlaying: Bool {
        current != nil && ApplicationMusicPlayer.shared.state.playbackStatus == .playing
    }

    func play(_ pick: MusicPick) async -> Bool {
        guard await MusicPickBrowser.requestAccess() else { return false }
        let player = ApplicationMusicPlayer.shared
        do {
            switch pick.kind {
            case .playlist:
                guard let playlist = try await Self.playlist(pick) else { return false }
                player.queue = ApplicationMusicPlayer.Queue(for: [playlist])
            case .album:
                guard let album = try await Self.album(pick) else { return false }
                player.queue = ApplicationMusicPlayer.Queue(for: [album])
            }
            player.state.shuffleMode = pick.shuffle ? .songs : .off
            player.state.repeatMode = .all
            try await player.prepareToPlay()
            try await player.play()
        } catch {
            return false
        }
        for _ in 0..<10 {
            if player.state.playbackStatus == .playing {
                current = pick
                return true
            }
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                break
            }
        }
        player.stop()
        return false
    }

    func stop() {
        guard current != nil else { return }
        ApplicationMusicPlayer.shared.stop()
        current = nil
    }

    private static func playlist(_ pick: MusicPick) async throws -> Playlist? {
        switch pick.source {
        case .catalog:
            let request = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: MusicItemID(pick.itemID))
            return try await request.response().items.first
        case .library:
            return try await MusicLibraryRequest<Playlist>().response().items
                .first { $0.id.rawValue == pick.itemID }
        }
    }

    private static func album(_ pick: MusicPick) async throws -> Album? {
        switch pick.source {
        case .catalog:
            let request = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(pick.itemID))
            return try await request.response().items.first
        case .library:
            return try await MusicLibraryRequest<Album>().response().items
                .first { $0.id.rawValue == pick.itemID }
        }
    }
}

// ============================================================
// MARK: - Fall-asleep music
// ============================================================

/// The playlist or album chosen on the Tonight tab, and its own sleep timer
/// (it runs without a Forge soundscape playing).
@MainActor
@Observable
final class SleepMusicSession {
    static let shared = SleepMusicSession()
    static let storageKey = "forge.sleep.music.pick.v1"

    var pick: MusicPick? {
        didSet { persist() }
    }
    private(set) var isPlaying = false
    private(set) var message: String?
    @ObservationIgnored private var timer: Task<Void, Never>?

    private init() {
        pick = Self.load()
    }

    /// Plays the pick. `minutes` 0 plays until stopped.
    func play(minutes: Int) async {
        guard let pick else { return }
        message = nil
        let started = await ForgeMusicPlayback.shared.play(pick)
        isPlaying = started
        guard started else {
            message = "Couldn't play \(pick.title). Check Apple Music, or pick another."
            return
        }
        timer?.cancel()
        guard minutes > 0 else { return }
        timer = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(Double(minutes) * 60))
            } catch {
                return
            }
            self?.stop()
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        ForgeMusicPlayback.shared.stop()
        isPlaying = false
    }

    private func persist() {
        if let pick, let data = try? JSONEncoder().encode(pick) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        }
    }

    private static func load() -> MusicPick? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(MusicPick.self, from: data)
    }
}

// ============================================================
// MARK: - Picker
// ============================================================

/// Library playlists, library albums, or an Apple Music search. One pick.
struct MusicPickSheet: View {
    var onPick: (MusicPick) -> Void
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Hashable {
        case playlists = "Playlists"
        case albums = "Albums"
        case search = "Search"
    }

    @State private var tab: Tab = .playlists
    @State private var items: [MusicPick] = []
    @State private var loading = false
    @State private var message: String?
    @State private var query = ""

    private var tabChoices: [ForgeSegmentOption<Tab>] {
        Tab.allCases.map { ForgeSegmentOption(value: $0, title: $0.rawValue) }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeSegmentedControl(tabChoices, selection: $tab, accent: .steel, bleed: 0)
                if tab == .search {
                    TextField("Search Apple Music", text: $query)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textPrimary)
                        .tint(.steel)
                        .submitLabel(.search)
                        .onSubmit { Task { await load() } }
                        .forgeWell()
                }
                content
            }
            .forgeScreenInsets(top: FDS.Spacing.lg)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color.background.ignoresSafeArea())
            .navigationTitle("Choose music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Color.textSecondary)
                }
            }
        }
        .task(id: tab) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            ProgressView()
                .tint(.steel)
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
        } else if let message {
            Text(message)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        } else if items.isEmpty {
            Text(emptyLine)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    ForEach(items) { item in
                        row(item)
                    }
                }
            }
        }
    }

    private var emptyLine: String {
        switch tab {
        case .playlists: return "No playlists in your library yet."
        case .albums: return "No albums in your library yet."
        case .search: return "Search for a playlist or album."
        }
    }

    private func row(_ item: MusicPick) -> some View {
        Button {
            ForgeHaptics.play(.selection)
            onPick(item)
            dismiss()
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: item.icon, tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(item.title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text([item.kindLabel, item.subtitle].compactMap { $0 }.joined(separator: " · "))
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: ForgeLayout.pairGap)
            }
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(item.kindLabel)")
    }

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            switch tab {
            case .playlists: items = try await MusicPickBrowser.libraryPlaylists()
            case .albums: items = try await MusicPickBrowser.libraryAlbums()
            case .search: items = try await MusicPickBrowser.search(query)
            }
        } catch let error as MusicPickBrowser.BrowseError {
            items = []
            message = error.message
        } catch {
            items = []
            message = "Couldn't load your music. Try again in a moment."
        }
    }
}

// ============================================================
// MARK: - Tonight card
// ============================================================

/// Fall asleep to a playlist or album, with the Tonight sleep timer.
struct SleepMusicPickCard: View {
    var minutes: Int
    @State private var session = SleepMusicSession.shared
    @State private var showPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("YOUR MUSIC")
            if let pick = session.pick {
                chosen(pick)
            } else {
                Text("Fall asleep to a playlist or album from Apple Music. The sleep timer stops it.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            ForgeChipButton(
                label: session.pick == nil ? "Choose a playlist or album" : "Change",
                icon: "music.note.list",
                energy: .steel,
                fillsWidth: true
            ) {
                showPicker = true
            }
            if let message = session.message {
                Text(message)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .steel)
        .sheet(isPresented: $showPicker) {
            MusicPickSheet { picked in
                var next = picked
                next.shuffle = session.pick?.shuffle ?? false
                session.pick = next
            }
        }
    }

    private func chosen(_ pick: MusicPick) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: pick.icon, tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(pick.title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text([pick.kindLabel, pick.subtitle].compactMap { $0 }.joined(separator: " · "))
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ForgeChipButton(
                    label: session.isPlaying ? "Stop" : "Play",
                    icon: session.isPlaying ? "stop.fill" : "play.fill",
                    energy: .steel,
                    selected: true
                ) {
                    if session.isPlaying {
                        session.stop()
                    } else {
                        Task { await session.play(minutes: minutes) }
                    }
                }
            }
            Toggle(isOn: shuffleBinding) {
                Text("Shuffle")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
            }
            .tint(.steel)
            .frame(minHeight: ForgeUX.minTap)
        }
    }

    private var shuffleBinding: Binding<Bool> {
        Binding(
            get: { session.pick?.shuffle ?? false },
            set: { value in session.pick?.shuffle = value }
        )
    }
}
