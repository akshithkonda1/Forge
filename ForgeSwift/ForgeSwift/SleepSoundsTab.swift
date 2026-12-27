import SwiftUI
import ForgeCore

enum SoundLibraryFilter: String, CaseIterable, Hashable {
    case all = "All"
    case sleep = "Sleep"
    case mindfulness = "Mindfulness"
    case nature = "Nature"
    case focus = "Focus"
    case binaural = "Binaural"
    case appleMusic = "Apple Music"

    var catalogCategory: SoundLibraryCategory? {
        switch self {
        case .sleep: return .sleep
        case .mindfulness: return .mindfulness
        case .nature: return .nature
        case .focus: return .focus
        case .binaural: return .binaural
        case .all, .appleMusic: return nil
        }
    }
}

struct SleepSoundsTab: View {
    var initialFilter: SoundLibraryFilter = .all

    @EnvironmentObject private var store: AppStore
    private let player = SleepWindDownPlayer.shared
    private let musicLibrary = AppleMusicLibraryStore.shared
    private let musicSession = SleepMusicSession.shared
    @State private var selectedFilter: SoundLibraryFilter
    @State private var sleepTimer: Int = 30
    @State private var savedMixConfirmation = false
    @State private var showMusicPicker = false
    @State private var appleMusicQuery = ""

    let timerOptions = SleepMixTimer.options
    private let fadeOutOptions: [Double] = [0, 15, 30, 60]
    @StateObject private var music = MusicControllerFactory.make(for: .appleMusic)
    @State private var playlists = SleepForgePlaylistStore.load()

    init(initialFilter: SoundLibraryFilter = .all) {
        self.initialFilter = initialFilter
        _selectedFilter = State(initialValue: initialFilter)
    }

    private var timerChoices: [ForgeSegmentOption<Int>] {
        timerOptions.map { ForgeSegmentOption(value: $0, title: SleepMixTimer.label($0)) }
    }

    private var fadeOutChoices: [ForgeSegmentOption<Double>] {
        fadeOutOptions.map { seconds in
            ForgeSegmentOption(value: seconds, title: seconds <= 0 ? "Off" : "\(Int(seconds))s")
        }
    }

    private var filterChoices: [ForgeSegmentOption<SoundLibraryFilter>] {
        SoundLibraryFilter.allCases.map { ForgeSegmentOption(value: $0, title: $0.rawValue) }
    }

    private var filteredPresets: [SoundMixPreset] {
        guard let category = selectedFilter.catalogCategory else {
            return SoundLibraryCatalog.presets
        }
        return SoundLibraryCatalog.presets.filter { $0.category == category }
    }

    private var groupedTracks: [(category: SoundLibraryCategory, tracks: [PremiumSoundTrack])] {
        SoundLibraryCatalog.grouped(for: selectedFilter.catalogCategory)
    }

    private var ariaRec: SoundLibraryCatalog.AriaRecommendation {
        let debt = HealthKitSleepService.shared.computeSleepDebt(from: store.health.sleepData)
        return SoundLibraryCatalog.ariaRecommendation(
            hour: Calendar.current.component(.hour, from: Date()),
            isMindfulness: selectedFilter == .mindfulness,
            readiness: store.health.readiness.overall,
            sleepDebtHours: debt
        )
    }

    var body: some View {
        @Bindable var player = player
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                if player.isPlaying {
                    nowPlaying(player)
                }

                if musicSession.isPlaying || musicSession.isPaused {
                    appleMusicNowPlayingCard
                }

                filterHeaderCard

                if selectedFilter == .appleMusic {
                    appleMusicUserLibraryCard
                    SleepAppleMusicCard(music: music, player: player, minutes: sleepTimer)
                    SleepMusicPickCard(minutes: sleepTimer)
                    timerCard
                } else {
                    ariaRecommendationCard

                    timerCard

                    if !filteredPresets.isEmpty {
                        presetsCard
                    }

                    if !playlists.isEmpty && selectedFilter == .all {
                        playlistsCard
                    }

                    ForEach(groupedTracks, id: \.category) { group in
                        premiumGroupCard(group)
                    }

                    if selectedFilter == .all {
                        appleMusicUserLibraryCard
                        SleepAppleMusicCard(music: music, player: player, minutes: sleepTimer)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeScreenInsets(top: FDS.Spacing.lg)
            .forgeAnimation(ForgeMotion.smooth, value: player.isPlaying)
            .forgeAnimation(ForgeMotion.snappy, value: selectedFilter)
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            musicLibrary.refreshAuthorization()
            if musicLibrary.isAuthorized {
                await musicLibrary.loadLibrary()
            }
        }
        .sheet(isPresented: $showMusicPicker) {
            MusicPickSheet { picked in
                Task { await musicLibrary.play(picked, sleepTimerMinutes: sleepTimer) }
            }
        }
    }

    // MARK: Filter Header

    private var filterHeaderCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                "SOUND LIBRARY",
                meta: selectedFilter == .appleMusic
                    ? musicLibrary.authorizationState.label
                    : "\(SoundLibraryCatalog.allTracks.count) stereo beds",
                metaColor: .steel,
                tint: .steel
            )
            ForgeSegmentedControl(
                filterChoices,
                selection: $selectedFilter,
                accent: selectedFilter.catalogCategory?.accent ?? .steel,
                bleed: ForgeLayout.cardPadding
            )
            Text(filterSubtitle)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .steel)
    }

    private var filterSubtitle: String {
        if let cat = selectedFilter.catalogCategory {
            return "\(cat.subtitle) Tap any second track to layer up to three."
        }
        if selectedFilter == .appleMusic {
            return "Browse your Apple Music playlists, recently played, and library tracks with Forge's sleep timer."
        }
        return "Synthesized on this iPhone for Sleep & Mindfulness — mix up to three layers or play from Apple Music."
    }

    // MARK: ARIA Recommendation

    private var ariaRecommendationCard: some View {
        let rec = ariaRec
        let presetActive = player.isPlaying && player.activeTracks.map(\.id) == rec.preset.trackIDs
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("ARIA RECOMMENDS", meta: rec.preset.category.rawValue, metaColor: rec.preset.tint, tint: .aurora)
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ARIAIdentityMark(state: .idle, mood: .calm, size: 22, amplitude: 0.24, showsPresence: true)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(rec.headline)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(rec.reason)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                Spacer(minLength: 0)
            }
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                ForgeSecondaryButton(
                    title: presetActive ? "Playing \(rec.preset.title)" : "Play \(rec.preset.title)",
                    icon: presetActive ? "waveform" : rec.preset.icon,
                    accent: rec.preset.tint
                ) {
                    ForgeHaptics.play(.press)
                    player.startPreset(rec.preset, minutes: sleepTimer)
                }
                ForgeChipButton(
                    label: rec.track.title,
                    icon: player.isTrackActive(rec.track) ? "waveform" : rec.track.icon,
                    energy: rec.track.tint,
                    selected: player.isTrackActive(rec.track)
                ) {
                    player.toggleTrack(rec.track, minutes: sleepTimer)
                }
            }
        }
        .forgeContentCard(tint: .aurora)
    }

    // MARK: Timer & Fade-Out

    private var timerCard: some View {
        @Bindable var player = player
        let fadeLabel = player.fadeOutSeconds <= 0 ? "Off" : "\(Int(player.fadeOutSeconds))s fade"
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("TIMER & FADE-OUT", meta: "\(SleepMixTimer.label(sleepTimer)) · \(fadeLabel)", metaColor: .steel)
            ForgeSegmentedControl(
                timerChoices,
                selection: $sleepTimer,
                accent: .steel,
                bleed: ForgeLayout.cardPadding
            )
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text("Smooth fade-out")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                ForgeSegmentedControl(
                    fadeOutChoices,
                    selection: $player.fadeOutSeconds,
                    accent: .steel,
                    bleed: ForgeLayout.cardPadding
                )
            }
            Text("Timer gently fades generated beds and pauses linked Apple Music.")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .steel)
    }

    // MARK: Curated Mix Presets

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("CURATED MIXES", meta: "\(filteredPresets.count)", metaColor: .steel)
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(filteredPresets) { preset in
                    presetRow(preset)
                }
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private func presetRow(_ preset: SoundMixPreset) -> some View {
        let isActive = player.isPlaying && player.activeTracks.map(\.id) == preset.trackIDs
        return Button {
            ForgeHaptics.play(.press)
            if isActive {
                player.stop()
            } else {
                player.startPreset(preset, minutes: sleepTimer)
            }
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: isActive ? "waveform" : preset.icon, tint: preset.tint)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    HStack(spacing: FDS.Spacing.xs) {
                        Text(preset.title)
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                            .lineLimit(2)
                        ForgeChip(label: preset.category.rawValue, energy: preset.tint, selected: isActive)
                    }
                    Text(preset.subtitle)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.leading)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: ForgeLayout.pairGap)
                Image(systemName: isActive ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: FDS.Icon.lg))
                    .foregroundStyle(isActive ? preset.tint : Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .fill(isActive ? preset.tint.opacity(0.12) : Color.wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .strokeBorder(isActive ? preset.tint.opacity(0.38) : Color.wellBorder, lineWidth: ForgeUX.hairline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .forgeAnimation(ForgeMotion.snappy, value: isActive)
        .accessibilityLabel("\(preset.title), \(preset.subtitle)")
        .accessibilityHint(isActive ? "Stops this curated mix" : "Plays this multi-layer mix")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: Saved Forge Playlists

    private var playlistsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("FORGE PLAYLISTS", meta: "\(playlists.count)", metaColor: .steel)
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                ForEach(playlists) { list in
                    playlistRow(list)
                }
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private func playlistRow(_ list: SleepForgePlaylist) -> some View {
        let duration = SleepMixTimer.label(list.minutes)
        let isMatchingMix = player.isPlaying && player.mix.map(\.rawValue) == list.kinds
        return HStack(spacing: ForgeLayout.pairGap) {
            Button {
                ForgeHaptics.play(.press)
                let kinds = list.kinds.compactMap(SleepSoundKind.init(rawValue:))
                player.startMix(kinds: kinds, minutes: list.minutes)
            } label: {
                ForgeListRow(
                    icon: isMatchingMix ? "waveform" : "music.note.list",
                    iconColor: isMatchingMix ? .vitality : .steel,
                    title: list.name,
                    trailing: duration
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.985))
            .accessibilityLabel("\(list.name), \(duration)")
            .accessibilityHint("Starts this mix")

            Button {
                ForgeHaptics.play(.selection)
                deletePlaylist(id: list.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                    .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.92))
            .accessibilityLabel("Delete \(list.name)")
        }
    }

    // MARK: Full 29-Track Premium Library Groups

    private func premiumGroupCard(_ group: (category: SoundLibraryCategory, tracks: [PremiumSoundTrack])) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(group.category.rawValue.uppercased(), meta: "\(group.tracks.count)", metaColor: group.category.accent, tint: group.category.accent)
            Text(group.category.subtitle)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(group.tracks) { track in
                    PremiumSoundTrackRow(
                        track: track,
                        isActive: player.isTrackActive(track),
                        onTap: {
                            ForgeHaptics.play(.selection)
                            player.toggleTrack(track, minutes: sleepTimer)
                        }
                    )
                }
            }
        }
        .forgeContentCard(tint: group.category.accent)
    }

    // MARK: Apple Music User Library & Search

    private var appleMusicUserLibraryCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "APPLE MUSIC LIBRARY", tint: .steel) {
                HStack(spacing: FDS.Spacing.sm) {
                    ForgeCardMeta(text: musicLibrary.authorizationState.label, color: musicLibrary.isAuthorized ? .vitality : .textTertiary)
                    if musicLibrary.isAuthorized {
                        ForgeTextLink(title: "Browse", accent: .steel) {
                            showMusicPicker = true
                        }
                        .accessibilityHint("Opens full Apple Music picker")
                    }
                }
            }

            if musicLibrary.isAuthorized {
                authorizedAppleMusicBody
            } else if musicLibrary.authorizationState == .denied || musicLibrary.authorizationState == .restricted {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    Text(MusicPickBrowser.BrowseError.noAccess.message)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    ForgeSecondaryButton(title: "Open Settings", icon: "gearshape.fill", accent: .steel) {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    Text("Connect Apple Music to play your own wind-down playlists, recently played albums, and calm library tracks with Forge's sleep timer.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    ForgeSecondaryButton(title: "Connect Apple Music", icon: "music.note.list", accent: .steel, isLoading: musicLibrary.isLoading) {
                        Task { await musicLibrary.requestAccessAndLoad() }
                    }
                }
            }

            if let error = musicLibrary.errorMessage {
                Text(error)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .steel)
    }

    @ViewBuilder
    private var authorizedAppleMusicBody: some View {
        MusicControlBar(controller: music, compact: false) {
            showMusicPicker = true
        }

        if selectedFilter == .appleMusic {
            HStack(spacing: ForgeLayout.rowGap) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
                TextField("Search Apple Music playlists, albums, songs…", text: $appleMusicQuery)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .tint(.steel)
                    .submitLabel(.search)
                    .onSubmit { Task { await musicLibrary.search(appleMusicQuery) } }
                if !appleMusicQuery.isEmpty {
                    Button {
                        appleMusicQuery = ""
                        Task { await musicLibrary.search("") }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .forgeWell()
        }

        if musicLibrary.isLoading || musicLibrary.isSearching {
            ForgeSkeletonWell(message: musicLibrary.isSearching ? "Searching Apple Music…" : "Loading your Apple Music library…", minHeight: 56)
        } else {
            if !musicLibrary.searchResults.isEmpty {
                appleMusicPickSection(title: "Search results", items: Array(musicLibrary.searchResults.prefix(8)))
            }
            if !musicLibrary.windDownPicks.isEmpty {
                appleMusicPickSection(title: "Calm picks from your library", items: Array(musicLibrary.windDownPicks.prefix(4)))
            }
            if !musicLibrary.recentlyPlayed.isEmpty {
                appleMusicPickSection(title: "Recently played", items: Array(musicLibrary.recentlyPlayed.prefix(selectedFilter == .appleMusic ? 8 : 4)))
            }
            if !musicLibrary.playlists.isEmpty {
                appleMusicPickSection(title: "Your playlists", items: Array(musicLibrary.playlists.prefix(selectedFilter == .appleMusic ? 10 : 4)))
            }
            if selectedFilter == .appleMusic, !musicLibrary.libraryTracks.isEmpty {
                appleMusicPickSection(title: "Library tracks", items: Array(musicLibrary.libraryTracks.prefix(8)))
            }
            if !musicLibrary.hasLoadedContent && musicLibrary.searchResults.isEmpty {
                ForgeEmptyNote(
                    title: "Your Apple Music library is quiet",
                    message: "Search for a sleep playlist or album, or open Browse to explore.",
                    systemImage: "music.note",
                    tint: .steel
                )
            }
        }
    }

    private func appleMusicPickSection(title: String, items: [MusicPick]) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(title.uppercased())
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .tracking(0.8)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForEach(items) { pick in
                    appleMusicPickRow(pick)
                }
            }
        }
    }

    private func appleMusicPickRow(_ pick: MusicPick) -> some View {
        let isCurrent = musicSession.pick?.id == pick.id && (musicSession.isPlaying || musicSession.isPaused)
        let meta = [pick.kindLabel, pick.subtitle].compactMap { $0 }.joined(separator: " · ")
        return Button {
            ForgeHaptics.play(.selection)
            Task {
                if isCurrent && musicSession.isPlaying {
                    musicSession.pause()
                } else {
                    await musicLibrary.play(pick, sleepTimerMinutes: sleepTimer)
                }
            }
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                pickArtwork(pick)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(pick.title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(2)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: ForgeLayout.pairGap)
                Image(systemName: isCurrent && musicSession.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: FDS.Icon.lg))
                    .foregroundStyle(isCurrent ? Color.steel : Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .fill(isCurrent ? Color.steel.opacity(0.12) : Color.wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .strokeBorder(isCurrent ? Color.steel.opacity(0.34) : Color.wellBorder, lineWidth: ForgeUX.hairline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .accessibilityLabel("\(pick.title), \(meta)")
        .accessibilityHint(isCurrent && musicSession.isPlaying ? "Pauses playback" : "Plays with the sleep timer")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    @ViewBuilder
    private func pickArtwork(_ pick: MusicPick) -> some View {
        if let url = pick.artworkURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    ForgeIconWell(systemImage: pick.icon, tint: .steel)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous))
        } else {
            ForgeIconWell(systemImage: pick.icon, tint: .steel)
        }
    }

    // MARK: Apple Music Active Session Banner

    @ViewBuilder
    private var appleMusicNowPlayingCard: some View {
        if let pick = musicSession.pick {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader(title: "APPLE MUSIC PLAYING", tint: .steel) {
                    SoundWaveformBadge(playing: musicSession.isPlaying)
                }
                HStack(spacing: ForgeLayout.rowGap) {
                    pickArtwork(pick)
                    VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                        Text(pick.title)
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                            .lineLimit(2)
                        if let range = musicSession.countdownRange {
                            Text(timerInterval: range, countsDown: true)
                                .font(HomeType.body)
                                .monospacedDigit()
                                .foregroundStyle(Color.steel)
                        } else {
                            Text(musicSession.isPaused ? "Paused" : "Playing until stopped")
                                .font(HomeType.body)
                                .foregroundStyle(Color.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                    ForgeSecondaryButton(
                        title: musicSession.isPlaying ? "Pause" : "Resume",
                        icon: musicSession.isPlaying ? "pause.fill" : "play.fill",
                        accent: .steel
                    ) {
                        Task { await musicSession.togglePlayPause(minutes: sleepTimer) }
                    }
                    ForgeSecondaryButton(title: "Stop", icon: "stop.fill", accent: .steel) {
                        ForgeHaptics.play(.selection)
                        musicSession.stop()
                    }
                }
            }
            .forgeContentCard(tint: .steel)
        }
    }

    private func saveMix() {
        SleepForgePlaylistStore.add(
            name: player.activeMixTitle,
            kinds: player.mix,
            minutes: sleepTimer
        )
        playlists = SleepForgePlaylistStore.load()
        ForgeHaptics.play(.success)
        savedMixConfirmation = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            savedMixConfirmation = false
        }
    }

    private func deletePlaylist(id: UUID) {
        playlists.removeAll { $0.id == id }
        SleepForgePlaylistStore.save(playlists)
    }

    // MARK: Now playing (the one hero)

    @ViewBuilder
    private func nowPlaying(_ player: SleepWindDownPlayer) -> some View {
        @Bindable var player = player
        let mixTitle = player.activeMixTitle
        let leadTint = player.activeTrack?.tint ?? player.kind.color
        let leadIcon = player.activeTrack?.icon ?? player.kind.icon
        let hasBinaural = player.activeTracks.contains(where: \.isStereoBinaural)
        let volumePercent = Int((player.volume * 100).rounded())
        VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeCardHeader(title: "Now playing", tint: leadTint) {
                HStack(spacing: FDS.Spacing.sm) {
                    ForgeCardMeta(text: "\(player.activeTracks.count)/3 layers", color: leadTint)
                    SoundWaveformBadge(playing: player.isPlaying)
                }
            }
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: leadIcon, tint: leadTint)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(mixTitle)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    SleepCountdownLabel(player: player)
                        .font(HomeType.metric)
                        .foregroundStyle(Color.textSecondary)
                        .monospacedDigit()
                        .forgeSingleLine()
                        .contentTransition(.numericText())
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Now playing \(mixTitle), \(player.remainingLabel)")

            if hasBinaural {
                HStack(spacing: FDS.Spacing.xs) {
                    Image(systemName: "headphones")
                        .font(.system(size: FDS.Icon.xs, weight: .semibold))
                        .foregroundStyle(Color.aurora)
                        .accessibilityHidden(true)
                    Text("True stereo binaural active — headphones give the cleanest beat.")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .forgeWell()
            }

            if player.activeTracks.count > 1 {
                ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                    ForEach(player.activeTracks) { layer in
                        ForgeChipButton(
                            label: layer.title,
                            icon: "xmark",
                            energy: layer.tint,
                            selected: true
                        ) {
                            player.toggleTrack(layer, minutes: sleepTimer)
                        }
                        .accessibilityLabel("Remove \(layer.title) from mix")
                    }
                }
            }

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                HStack {
                    Text("Volume")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                    Spacer()
                    Text("\(volumePercent)%")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textSecondary)
                        .monospacedDigit()
                }
                HStack(spacing: ForgeLayout.rowGap) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: FDS.Icon.xs))
                        .foregroundStyle(Color.textTertiary)
                        .accessibilityHidden(true)
                    Slider(value: $player.volume, in: 0...1)
                        .tint(leadTint)
                        .accessibilityLabel("Volume")
                        .accessibilityValue("\(volumePercent) percent")
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: FDS.Icon.xs))
                        .foregroundStyle(Color.textTertiary)
                        .accessibilityHidden(true)
                }
            }

            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                ForgeSecondaryButton(title: "Stop", icon: "stop.fill", accent: .steel) {
                    ForgeHaptics.play(.selection)
                    player.stop()
                }
                ForgeSecondaryButton(
                    title: savedMixConfirmation ? "Saved" : "Save mix",
                    icon: savedMixConfirmation ? "checkmark" : "plus",
                    accent: savedMixConfirmation ? .vitality : .steel
                ) {
                    saveMix()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard(tint: leadTint)
        .accessibilityElement(children: .contain)
    }
}

struct PremiumSoundTrackRow: View {
    let track: PremiumSoundTrack
    let isActive: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: isActive ? "waveform" : track.icon, tint: track.tint)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    HStack(spacing: FDS.Spacing.xs) {
                        Text(track.title)
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                            .lineLimit(2)
                        if track.isStereoBinaural {
                            Image(systemName: "headphones")
                                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                                .foregroundStyle(track.tint)
                                .accessibilityLabel("Stereo binaural")
                        }
                    }
                    Text(track.subtitle)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.leading)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: ForgeLayout.pairGap)
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: FDS.Icon.md, weight: .semibold))
                        .foregroundStyle(track.tint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, isActive ? FDS.Spacing.sm : 0)
            .padding(.vertical, isActive ? FDS.Spacing.xs : 0)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .fill(isActive ? track.tint.opacity(0.10) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .strokeBorder(isActive ? track.tint.opacity(0.34) : Color.clear, lineWidth: ForgeUX.hairline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .forgeAnimation(ForgeMotion.snappy, value: isActive)
        .accessibilityLabel("\(track.title). \(track.subtitle)\(track.isStereoBinaural ? " Stereo binaural." : "")")
        .accessibilityHint(isActive ? "Removes from active mix" : "Plays or layers into active mix")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

struct SleepAppleMusicCard: View {
    @ObservedObject var music: AnyMusicController
    @Bindable var player: SleepWindDownPlayer
    var minutes: Int

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("APPLE MUSIC")
            Text("Play anything from Apple Music — the sleep timer can pause it too.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            if music.isAuthorized {
                connectedContent
            } else {
                ForgeSecondaryButton(title: "Connect Apple Music", icon: "music.note", accent: .steel) {
                    Task { await music.requestAccess() }
                }
            }
        }
        .forgeContentCard(tint: .steel)
        .onAppear { music.refresh() }
    }

    private var isPlaying: Bool {
        music.nowPlaying?.isPlaying == true
    }

    private var connectedContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(music.nowPlaying?.title ?? "Nothing playing")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(music.nowPlaying?.artist ?? "Play from Apple Music, then link the timer")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ForgeChipButton(
                    label: isPlaying ? "Pause" : "Play",
                    icon: isPlaying ? "pause.fill" : "play.fill",
                    energy: .steel,
                    selected: true
                ) {
                    music.togglePlayPause()
                    player.linksAppleMusic = true
                }
            }
            Toggle(isOn: $player.linksAppleMusic) {
                Text("Stop Apple Music with the timer")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
            }
            .tint(.steel)
            .frame(minHeight: ForgeUX.minTap)
        }
    }
}

struct SoundLibraryRow: View {
    let sound: SleepSoundItem
    let isActive: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: isActive ? "waveform" : sound.icon, tint: sound.color)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(sound.name)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(sound.blurb)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.leading)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: ForgeLayout.pairGap)
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: FDS.Icon.md, weight: .semibold))
                        .foregroundStyle(sound.color)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, isActive ? FDS.Spacing.sm : 0)
            .padding(.vertical, isActive ? FDS.Spacing.xs : 0)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .fill(isActive ? sound.color.opacity(0.10) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .strokeBorder(isActive ? sound.color.opacity(0.32) : Color.clear, lineWidth: ForgeUX.hairline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .forgeAnimation(ForgeMotion.snappy, value: isActive)
        .accessibilityLabel("\(sound.name). \(sound.blurb)")
        .accessibilityHint(isActive ? "Removes from active mix" : "Starts or layers into active mix")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

struct SleepCountdownLabel: View {
    let player: SleepWindDownPlayer

    var body: some View {
        Group {
            if let range = player.countdownRange {
                Text(timerInterval: range, countsDown: true)
            } else {
                Text(player.remainingLabel)
            }
        }
        .monospacedDigit()
    }
}

struct SoundWaveformBadge: View {
    var playing: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(
            minimumInterval: 1.0 / 12.0,
            paused: reduceMotion || scenePhase != .active || !playing
        )) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: FDS.Spacing.xxs) {
                ForEach(0..<6, id: \.self) { i in
                    let h = reduceMotion ? 8.0 : 4 + 8 * abs(sin(t * 3 + Double(i) * 0.7))
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Color.steel.opacity(0.7))
                        .frame(width: 2, height: CGFloat(h))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
