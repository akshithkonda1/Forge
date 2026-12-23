import Foundation
#if canImport(MusicKit)
import MusicKit
#endif
import Observation
import SwiftUI
import ForgeCore

// ============================================================
// MARK: - A playlist, album, or track someone picked
// ============================================================

/// Apple Music the user chose for waking, wind-down, or mindfulness: a playlist,
/// album, or track from their library or the Apple Music catalog. Stored by id
/// and re-fetched at play time so it follows edits to the playlist.
struct MusicPick: Codable, Equatable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        case playlist
        case album
        case song
    }

    enum Source: String, Codable, Hashable, Sendable {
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
    var artworkURL: URL? = nil
    var isRecentlyPlayed: Bool = false

    private enum CodingKeys: String, CodingKey {
        case kind, source, itemID, title, subtitle, shuffle, artworkURL, isRecentlyPlayed
    }

    init(
        kind: Kind,
        source: Source,
        itemID: String,
        title: String,
        subtitle: String? = nil,
        shuffle: Bool = false,
        artworkURL: URL? = nil,
        isRecentlyPlayed: Bool = false
    ) {
        self.kind = kind
        self.source = source
        self.itemID = itemID
        self.title = title
        self.subtitle = subtitle
        self.shuffle = shuffle
        self.artworkURL = artworkURL
        self.isRecentlyPlayed = isRecentlyPlayed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        source = try c.decode(Source.self, forKey: .source)
        itemID = try c.decode(String.self, forKey: .itemID)
        title = try c.decode(String.self, forKey: .title)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        shuffle = try c.decodeIfPresent(Bool.self, forKey: .shuffle) ?? false
        artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        isRecentlyPlayed = try c.decodeIfPresent(Bool.self, forKey: .isRecentlyPlayed) ?? false
    }

    var id: String { "\(source.rawValue)-\(kind.rawValue)-\(itemID)" }

    var icon: String {
        switch kind {
        case .playlist: return "music.note.list"
        case .album:    return "square.stack"
        case .song:     return "music.note"
        }
    }

    var kindLabel: String {
        switch kind {
        case .playlist: return "Playlist"
        case .album:    return "Album"
        case .song:     return "Track"
        }
    }
}

// ============================================================
// MARK: - Browsing
// ============================================================

/// Reads the user's library, recently played items, and searches the catalog.
/// Library reads need Music access only. Catalog search also needs MusicKit
/// enabled for Forge's App ID; when it is not, search says so instead of failing silently.
enum MusicPickBrowser {
    enum MusicAuthorizationState: String, Equatable, Sendable {
        case notDetermined
        case authorized
        case denied
        case restricted
        case unavailable

        var label: String {
            switch self {
            case .notDetermined: return "Not connected"
            case .authorized:    return "Connected"
            case .denied:        return "Access denied"
            case .restricted:    return "Restricted"
            case .unavailable:   return "Unavailable"
            }
        }
    }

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

    static var authorizationState: MusicAuthorizationState {
        #if canImport(MusicKit)
        switch MusicAuthorization.currentStatus {
        case .notDetermined: return .notDetermined
        case .authorized:    return .authorized
        case .denied:        return .denied
        case .restricted:    return .restricted
        @unknown default:    return .unavailable
        }
        #else
        return .unavailable
        #endif
    }

    static var isAuthorized: Bool {
        authorizationState == .authorized
    }

    static func requestAccess() async -> Bool {
        #if canImport(MusicKit)
        switch MusicAuthorization.currentStatus {
        case .authorized:
            return true
        case .notDetermined:
            return await MusicAuthorization.request() == .authorized
        default:
            return false
        }
        #else
        return false
        #endif
    }

    static func libraryPlaylists(limit: Int = 40) async throws -> [MusicPick] {
        #if canImport(MusicKit)
        guard await requestAccess() else { throw BrowseError.noAccess }
        var request = MusicLibraryRequest<Playlist>()
        request.limit = limit
        let response = try await request.response()
        return response.items.map { pick(playlist: $0, source: .library) }
        #else
        throw BrowseError.noAccess
        #endif
    }

    static func libraryAlbums(limit: Int = 40) async throws -> [MusicPick] {
        #if canImport(MusicKit)
        guard await requestAccess() else { throw BrowseError.noAccess }
        var request = MusicLibraryRequest<Album>()
        request.limit = limit
        let response = try await request.response()
        return response.items.map { pick(album: $0, source: .library) }
        #else
        throw BrowseError.noAccess
        #endif
    }

    static func librarySongs(limit: Int = 30) async throws -> [MusicPick] {
        #if canImport(MusicKit)
        guard await requestAccess() else { throw BrowseError.noAccess }
        var request = MusicLibraryRequest<Song>()
        request.limit = limit
        let response = try await request.response()
        return response.items.map { pick(song: $0, source: .library) }
        #else
        throw BrowseError.noAccess
        #endif
    }

    static func recentlyPlayed(limit: Int = 16) async throws -> [MusicPick] {
        #if canImport(MusicKit)
        guard await requestAccess() else { throw BrowseError.noAccess }
        var results: [MusicPick] = []
        var seen = Set<String>()

        var containerRequest = MusicRecentlyPlayedContainerRequest()
        containerRequest.limit = min(limit, 12)
        if let containerResponse = try? await containerRequest.response() {
            for item in containerResponse.items {
                let candidate: MusicPick?
                switch item {
                case .playlist(let playlist):
                    candidate = pick(playlist: playlist, source: .library, isRecentlyPlayed: true)
                case .album(let album):
                    candidate = pick(album: album, source: .library, isRecentlyPlayed: true)
                default:
                    candidate = nil
                }
                if let candidate, seen.insert(candidate.id).inserted {
                    results.append(candidate)
                }
            }
        }

        var songRequest = MusicRecentlyPlayedRequest<Song>()
        songRequest.limit = min(limit, 12)
        if let songResponse = try? await songRequest.response() {
            for song in songResponse.items {
                let candidate = pick(song: song, source: .library, isRecentlyPlayed: true)
                if seen.insert(candidate.id).inserted {
                    results.append(candidate)
                }
            }
        }

        return Array(results.prefix(limit))
        #else
        throw BrowseError.noAccess
        #endif
    }

    static func search(_ term: String) async throws -> [MusicPick] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        #if canImport(MusicKit)
        guard await requestAccess() else { throw BrowseError.noAccess }
        do {
            var request = MusicCatalogSearchRequest(term: trimmed, types: [Playlist.self, Album.self, Song.self])
            request.limit = 15
            let response = try await request.response()
            let playlists = response.playlists.map { pick(playlist: $0, source: .catalog) }
            let albums = response.albums.map { pick(album: $0, source: .catalog) }
            let songs = response.songs.map { pick(song: $0, source: .catalog) }
            return playlists + albums + songs
        } catch {
            throw BrowseError.catalogUnavailable
        }
        #else
        throw BrowseError.catalogUnavailable
        #endif
    }

    /// Surfaces user playlists/tracks whose names fit sleep, wind-down, calm, or mindfulness.
    static func calmSuggestions(from items: [MusicPick]) -> [MusicPick] {
        let keywords = [
            "sleep", "night", "calm", "chill", "ambient", "mindful", "meditat",
            "piano", "acoustic", "lofi", "lo-fi", "rain", "soft", "focus",
            "breath", "wind", "slow", "relax", "peace", "zen", "instrumental"
        ]
        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.id).inserted }
        let matched = unique.filter { item in
            let haystack = "\(item.title) \(item.subtitle ?? "")".lowercased()
            return keywords.contains(where: { haystack.contains($0) })
        }
        return matched.isEmpty ? Array(unique.prefix(6)) : matched
    }

    #if canImport(MusicKit)
    static func pick(playlist: Playlist, source: MusicPick.Source, isRecentlyPlayed: Bool = false) -> MusicPick {
        MusicPick(
            kind: .playlist,
            source: source,
            itemID: playlist.id.rawValue,
            title: playlist.name,
            subtitle: playlist.curatorName,
            artworkURL: playlist.artwork?.url(width: 120, height: 120),
            isRecentlyPlayed: isRecentlyPlayed
        )
    }

    static func pick(album: Album, source: MusicPick.Source, isRecentlyPlayed: Bool = false) -> MusicPick {
        MusicPick(
            kind: .album,
            source: source,
            itemID: album.id.rawValue,
            title: album.title,
            subtitle: album.artistName,
            artworkURL: album.artwork?.url(width: 120, height: 120),
            isRecentlyPlayed: isRecentlyPlayed
        )
    }

    static func pick(song: Song, source: MusicPick.Source, isRecentlyPlayed: Bool = false) -> MusicPick {
        MusicPick(
            kind: .song,
            source: source,
            itemID: song.id.rawValue,
            title: song.title,
            subtitle: song.artistName,
            artworkURL: song.artwork?.url(width: 120, height: 120),
            isRecentlyPlayed: isRecentlyPlayed
        )
    }
    #endif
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
        #if canImport(MusicKit)
        current != nil && ApplicationMusicPlayer.shared.state.playbackStatus == .playing
        #else
        false
        #endif
    }

    var isPaused: Bool {
        #if canImport(MusicKit)
        current != nil && ApplicationMusicPlayer.shared.state.playbackStatus == .paused
        #else
        false
        #endif
    }

    func play(_ pick: MusicPick) async -> Bool {
        #if canImport(MusicKit)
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
            case .song:
                guard let song = try await Self.song(pick) else { return false }
                player.queue = ApplicationMusicPlayer.Queue(for: [song])
            }
            player.state.shuffleMode = pick.shuffle ? .songs : .off
            player.state.repeatMode = pick.kind == .song ? .one : .all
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
        #else
        return false
        #endif
    }

    func pause() {
        #if canImport(MusicKit)
        guard current != nil else { return }
        ApplicationMusicPlayer.shared.pause()
        #endif
    }

    func resume() async -> Bool {
        #if canImport(MusicKit)
        guard current != nil else { return false }
        do {
            try await ApplicationMusicPlayer.shared.play()
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    func stop() {
        #if canImport(MusicKit)
        guard current != nil else { return }
        ApplicationMusicPlayer.shared.stop()
        current = nil
        #endif
    }

    #if canImport(MusicKit)
    private static func playlist(_ pick: MusicPick) async throws -> Playlist? {
        let itemID = MusicItemID(pick.itemID)
        switch pick.source {
        case .catalog:
            let request = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: itemID)
            if let catalogItem = try? await request.response().items.first {
                return catalogItem
            }
            return try await MusicLibraryRequest<Playlist>().response().items
                .first { $0.id.rawValue == pick.itemID }
        case .library:
            if let libraryItem = try? await MusicLibraryRequest<Playlist>().response().items
                .first(where: { $0.id.rawValue == pick.itemID }) {
                return libraryItem
            }
            let catalogRequest = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: itemID)
            return try await catalogRequest.response().items.first
        }
    }

    private static func album(_ pick: MusicPick) async throws -> Album? {
        let itemID = MusicItemID(pick.itemID)
        switch pick.source {
        case .catalog:
            let request = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: itemID)
            if let catalogItem = try? await request.response().items.first {
                return catalogItem
            }
            return try await MusicLibraryRequest<Album>().response().items
                .first { $0.id.rawValue == pick.itemID }
        case .library:
            if let libraryItem = try? await MusicLibraryRequest<Album>().response().items
                .first(where: { $0.id.rawValue == pick.itemID }) {
                return libraryItem
            }
            let catalogRequest = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: itemID)
            return try await catalogRequest.response().items.first
        }
    }

    private static func song(_ pick: MusicPick) async throws -> Song? {
        let itemID = MusicItemID(pick.itemID)
        switch pick.source {
        case .catalog:
            let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: itemID)
            if let catalogItem = try? await request.response().items.first {
                return catalogItem
            }
            return try await MusicLibraryRequest<Song>().response().items
                .first { $0.id.rawValue == pick.itemID }
        case .library:
            if let libraryItem = try? await MusicLibraryRequest<Song>().response().items
                .first(where: { $0.id.rawValue == pick.itemID }) {
                return libraryItem
            }
            let catalogRequest = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: itemID)
            return try await catalogRequest.response().items.first
        }
    }
    #endif
}

// ============================================================
// MARK: - Fall-asleep & mindfulness Apple Music session
// ============================================================

/// The playlist, album, or track chosen on the Sleep Sound Library / Tonight tab,
/// with its own sleep timer (runs independently or linked to the wind-down timer).
@MainActor
@Observable
final class SleepMusicSession {
    static let shared = SleepMusicSession()
    static let storageKey = "forge.sleep.music.pick.v1"

    var pick: MusicPick? {
        didSet { persist() }
    }
    private(set) var isPlaying = false
    private(set) var isPaused = false
    private(set) var endsAt: Date?
    private(set) var message: String?
    @ObservationIgnored private var timer: Task<Void, Never>?

    var countdownRange: ClosedRange<Date>? {
        guard isPlaying, !isPaused, let endsAt, endsAt > Date() else { return nil }
        return Date()...endsAt
    }

    private init() {
        pick = Self.load()
    }

    func play(_ newPick: MusicPick, minutes: Int) async {
        var next = newPick
        next.shuffle = pick?.shuffle ?? newPick.shuffle
        pick = next
        await play(minutes: minutes)
    }

    /// Plays the pick. `minutes` 0 plays until stopped.
    func play(minutes: Int) async {
        guard let pick else { return }
        message = nil
        let started = await ForgeMusicPlayback.shared.play(pick)
        isPlaying = started
        isPaused = false
        guard started else {
            endsAt = nil
            message = "Couldn't play \(pick.title). Check Apple Music, or pick another."
            return
        }
        scheduleStop(minutes: minutes)
    }

    func pause() {
        guard isPlaying else { return }
        ForgeMusicPlayback.shared.pause()
        isPlaying = false
        isPaused = true
        timer?.cancel()
        timer = nil
        endsAt = nil
    }

    func togglePlayPause(minutes: Int) async {
        if isPlaying {
            pause()
        } else if isPaused, await ForgeMusicPlayback.shared.resume() {
            isPlaying = true
            isPaused = false
            scheduleStop(minutes: minutes)
        } else {
            await play(minutes: minutes)
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        endsAt = nil
        ForgeMusicPlayback.shared.stop()
        isPlaying = false
        isPaused = false
    }

    private func scheduleStop(minutes: Int) {
        timer?.cancel()
        timer = nil
        guard minutes > 0 else {
            endsAt = nil
            return
        }
        let target = Date().addingTimeInterval(TimeInterval(minutes) * 60)
        endsAt = target
        timer = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(Double(minutes) * 60))
            } catch {
                return
            }
            self?.stop()
        }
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
// MARK: - Observable Apple Music User Library Store
// ============================================================

/// Pulls the user's Apple Music playlists, recently played items, and library
/// tracks directly into the Sleep & Mindfulness Sound Library with graceful
/// authorization handling and fallback.
@MainActor
@Observable
final class AppleMusicLibraryStore {
    static let shared = AppleMusicLibraryStore()

    private(set) var authorizationState: MusicPickBrowser.MusicAuthorizationState = MusicPickBrowser.authorizationState
    private(set) var isLoading = false
    private(set) var isSearching = false
    private(set) var playlists: [MusicPick] = []
    private(set) var albums: [MusicPick] = []
    private(set) var recentlyPlayed: [MusicPick] = []
    private(set) var libraryTracks: [MusicPick] = []
    private(set) var searchResults: [MusicPick] = []
    private(set) var errorMessage: String?
    @ObservationIgnored private var lastLoadedAt: Date?

    var isAuthorized: Bool { authorizationState == .authorized }

    var hasLoadedContent: Bool {
        !playlists.isEmpty || !recentlyPlayed.isEmpty || !libraryTracks.isEmpty || !albums.isEmpty
    }

    /// Calm, wind-down, and mindfulness picks surfaced from the user's own Apple Music data.
    var windDownPicks: [MusicPick] {
        MusicPickBrowser.calmSuggestions(from: recentlyPlayed + playlists + libraryTracks)
    }

    private init() {}

    func refreshAuthorization() {
        authorizationState = MusicPickBrowser.authorizationState
    }

    func requestAccessAndLoad() async {
        let granted = await MusicPickBrowser.requestAccess()
        authorizationState = MusicPickBrowser.authorizationState
        if granted {
            errorMessage = nil
            await loadLibrary(force: true)
        } else {
            errorMessage = MusicPickBrowser.BrowseError.noAccess.message
        }
    }

    func loadLibrary(force: Bool = false) async {
        refreshAuthorization()
        guard isAuthorized else { return }
        if !force, let last = lastLoadedAt, Date().timeIntervalSince(last) < 120, hasLoadedContent {
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        async let playlistsTask = try? MusicPickBrowser.libraryPlaylists()
        async let recentTask = try? MusicPickBrowser.recentlyPlayed()
        async let songsTask = try? MusicPickBrowser.librarySongs()
        async let albumsTask = try? MusicPickBrowser.libraryAlbums()

        let loadedPlaylists = await playlistsTask ?? []
        let loadedRecent = await recentTask ?? []
        let loadedSongs = await songsTask ?? []
        let loadedAlbums = await albumsTask ?? []

        playlists = loadedPlaylists
        recentlyPlayed = loadedRecent
        libraryTracks = loadedSongs
        albums = loadedAlbums
        lastLoadedAt = Date()
    }

    func search(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            searchResults = try await MusicPickBrowser.search(trimmed)
        } catch let error as MusicPickBrowser.BrowseError {
            searchResults = []
            errorMessage = error.message
        } catch {
            searchResults = []
            errorMessage = "Couldn't search Apple Music right now."
        }
    }

    func play(_ pick: MusicPick, sleepTimerMinutes: Int) async {
        SleepWindDownPlayer.shared.linksAppleMusic = true
        await SleepMusicSession.shared.play(pick, minutes: sleepTimerMinutes)
    }

    func stop() {
        SleepMusicSession.shared.stop()
    }
}

// ============================================================
// MARK: - Picker
// ============================================================

/// Recently played, library playlists, albums, songs, or an Apple Music search.
struct MusicPickSheet: View {
    var onPick: (MusicPick) -> Void
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Hashable {
        case recent = "Recent"
        case playlists = "Playlists"
        case albums = "Albums"
        case songs = "Songs"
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
        case .recent:    return "Nothing recently played in Apple Music yet."
        case .playlists: return "No playlists in your library yet."
        case .albums:    return "No albums in your library yet."
        case .songs:     return "No library tracks found yet."
        case .search:    return "Search for a playlist, album, or track."
        }
    }

    private func row(_ item: MusicPick) -> some View {
        Button {
            ForgeHaptics.play(.selection)
            onPick(item)
            dismiss()
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                pickThumbnail(item)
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

    @ViewBuilder
    private func pickThumbnail(_ item: MusicPick) -> some View {
        if let url = item.artworkURL {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                        .accessibilityIgnoresInvertColors()
                } else {
                    ForgeIconWell(systemImage: item.icon, tint: .steel)
                }
            }
            .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
            .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous))
            .accessibilityHidden(true)
        } else {
            ForgeIconWell(systemImage: item.icon, tint: .steel)
        }
    }

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            switch tab {
            case .recent:    items = try await MusicPickBrowser.recentlyPlayed()
            case .playlists: items = try await MusicPickBrowser.libraryPlaylists()
            case .albums:    items = try await MusicPickBrowser.libraryAlbums()
            case .songs:     items = try await MusicPickBrowser.librarySongs()
            case .search:    items = try await MusicPickBrowser.search(query)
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

/// Fall asleep to a playlist, album, or track, with the Tonight sleep timer.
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
                Text("Fall asleep to a playlist, album, or track from Apple Music. The sleep timer stops it.")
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
                    if let range = session.countdownRange {
                        Text(timerInterval: range, countsDown: true)
                            .font(HomeType.micro)
                            .monospacedDigit()
                            .foregroundStyle(Color.steel)
                    }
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
            if pick.kind != .song {
                Toggle(isOn: shuffleBinding) {
                    Text("Shuffle")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                }
                .tint(.steel)
                .frame(minHeight: ForgeUX.minTap)
            }
        }
    }

    private var shuffleBinding: Binding<Bool> {
        Binding(
            get: { session.pick?.shuffle ?? false },
            set: { value in session.pick?.shuffle = value }
        )
    }
}
