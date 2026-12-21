import SwiftData
import SwiftUI
import UIKit

struct MultiplayerContainerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var settings: [AppSettingsRecord]
    @StateObject private var coordinator: MatchCoordinator
    @Binding var showSettings: Bool
    @Binding var showStats: Bool
    @State private var nickname = ""
    @State private var selectedRegionID: String?
    @State private var selectedLineID: String?
    @State private var selectedRoom: DiscoveredRoom?
    @State private var roomCodeEntry = ""
    @State private var recordedMatchIDs = Set<UUID>()
    @FocusState private var nicknameFocused: Bool
    let catalog: TransitCatalog

    init(
        catalog: TransitCatalog,
        showSettings: Binding<Bool>,
        showStats: Binding<Bool>,
    ) {
        self.catalog = catalog
        _coordinator = StateObject(wrappedValue: MatchCoordinator(catalog: catalog))
        // 첫 화면부터 기본 지역·노선의 강조색으로 그려 탭을 열 때 색 전환·햅틱이 생기지 않게 한다.
        let firstRegion = catalog.regions.min { $0.sortOrder < $1.sortOrder }
        _selectedRegionID = State(initialValue: firstRegion?.id)
        _selectedLineID = State(initialValue: firstRegion.flatMap { catalog.lines(in: $0).first?.id })
        _showSettings = showSettings
        _showStats = showStats
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                // 경기 진행(카운트다운·문제·라운드 결과·최종 결과) 중에는 탭 바를 숨긴다.
                .toolbarVisibility(isMatchInProgress ? .hidden : .automatic, for: .tabBar)
                .toolbar {
                    AppToolbar(
                        showStats: $showStats,
                        showSettings: $showSettings,
                    )
                }
        }
        .task { initialize() }
        .onChange(of: selectedRegionID) { _, _ in selectedLineID = selectedRegion.flatMap { catalog.lines(in: $0).first?.id } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { coordinator.applicationMovedToBackground() }
        }
        .onChange(of: coordinator.screenState) { _, state in
            guard state == .matchResult else { return }
            recordResultIfNeeded()
        }
        .sheet(item: $selectedRoom) { room in
            JoinCodeView(room: room, code: $roomCodeEntry) {
                selectedRoom = nil
                coordinator.join(room: room, code: roomCodeEntry)
            }
        }
        // 홈에서는 선택한 노선, 로비·경기·결과에서는 방 설정 노선 색으로 화면 전체 강조색을 맞춘다.
        .animatedSubwayAccent(
            screenAccent,
            hapticsEnabled: (settings.first?.hapticsEnabled ?? true) && coordinator.screenState == .home
        )
    }

    private var screenAccent: SubwayAccent {
        switch coordinator.screenState {
        case .home: SubwayAccent(line: selectedLine)
        default: SubwayAccent(line: configuredLine ?? selectedLine)
        }
    }

    private var configuredLine: Line? {
        coordinator.configuration.flatMap { catalog.lineByID[$0.lineID] }
    }

    private var isMatchInProgress: Bool {
        switch coordinator.screenState {
        case .countdown, .playing, .roundResult, .matchResult: true
        default: false
        }
    }

    @ViewBuilder private var content: some View {
        switch coordinator.screenState {
        case .home:
            home
        case .browsing:
            if let service = coordinator.service as? NearbyMatchService {
                RoomBrowserView(
                    service: service,
                    select: { selectedRoom = $0 },
                    exit: { coordinator.leave() }
                )
            }
        case .joining:
            progress(
                title: AppLocalization.text("multiplayer.joining.title"),
                message: AppLocalization.text("multiplayer.joining.message")
            )
        case .lobby:
            lobby
        case .countdown, .playing, .roundResult:
            // 한 갈래로 묶어야 라운드가 바뀌어도 같은 화면이 유지되어 표지판이 이어서 움직인다.
            MultiplayerPlayView(coordinator: coordinator, catalog: catalog, countdown: countdownValue)
        case .matchResult:
            result
        case .cancelled(let message), .failed(let message):
            failure(message)
        }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SubwayHomeHeader(
                    symbol: "person.2.fill",
                    title: AppLocalization.text("multiplayer.home.title"),
                    message: AppLocalization.text("multiplayer.simultaneousMatch")
                )

                VStack(alignment: .leading, spacing: 0) {
                    selectionRow(AppLocalization.text("multiplayer.nickname.label"), systemImage: "person.fill") {
                        TextField(AppLocalization.text("multiplayer.nickname.placeholder"), text: $nickname)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel(AppLocalization.text("multiplayer.nickname.label"))
                            .accessibilityHint(AppLocalization.text("multiplayer.nickname.placeholder"))
                            .focused($nicknameFocused)
                            .submitLabel(.done)
                            .onSubmit { nicknameFocused = false }
                            .onChange(of: nickname) { _, value in saveNickname(value) }
                    }
                    Divider().padding(.leading, 38)
                    sectionTitle(AppLocalization.text("common.region"), systemImage: "map")
                    RegionSegmentedControl(
                        title: AppLocalization.text("common.region"),
                        regions: regions,
                        selection: $selectedRegionID
                    )
                    Divider().padding(.vertical, 12)
                    LineChipPicker(
                        lines: lines,
                        selection: $selectedLineID,
                        scrollResetKey: selectedRegionID
                    ) {
                        sectionTitle(AppLocalization.text("common.line"), systemImage: "tram.fill")
                    }
                }
                .padding(.horizontal, SubwayTheme.selectionCardInset)
                .padding(.top, 4)
                .padding(.bottom, 16)
                .subwayPanelBackground()

                // 경기 규칙은 한 줄 요약으로 보여 줘 홈 첫 화면에 선택 카드가 다 들어오게 한다.
                SubwayPanel(accented: true) {
                    Label(AppLocalization.text("multiplayer.rulesSummary"), systemImage: "timer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(SubwayTheme.ink)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 4)
                }
            }
            .padding(.horizontal, AppLayout.pageHorizontal)
            .padding(.vertical, AppLayout.pageVertical)
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollContentBackground(.hidden)
        .background { StationWallView().ignoresSafeArea() }
        // 방 만들기·찾기는 탭 바 바로 위에 고정해 작은 화면에서도 첫 화면에 보이게 한다.
        .subwayBottomActionBar { homeActions }
        .onScrollPhaseChange { _, phase in
            if phase.isScrolling { nicknameFocused = false }
        }
    }

    private var homeActions: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                guard let regionID = selectedRegionID, let lineID = selectedLineID else { return }
                coordinator.host(
                    configuration: MultiplayerRoomConfiguration(regionID: regionID, lineID: lineID),
                    nickname: validNickname
                )
            } label: {
                Label(AppLocalization.text("multiplayer.createRoom"), systemImage: "plus.circle.fill")
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(SubwayActionButtonStyle(prominent: true, minHeight: SubwayTheme.controlHeight))
            .disabled(!canEnterMultiplayer || selectedLine == nil)

            Button {
                coordinator.browse(nickname: validNickname)
            } label: {
                Label(AppLocalization.text("multiplayer.findNearbyRoom"), systemImage: "dot.radiowaves.left.and.right")
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(SubwayActionButtonStyle(prominent: false, minHeight: SubwayTheme.controlHeight))
            .disabled(!canEnterMultiplayer)
        }
        .controlSize(.large)
    }

    private var lobby: some View {
        ScrollView {
            VStack(spacing: 24) {
                if coordinator.isHost {
                    VStack(spacing: 6) {
                        Text(AppLocalization.text("multiplayer.joinCode")).font(.headline).foregroundStyle(.secondary)
                        Text(coordinator.roomCode)
                            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                            .textSelection(.enabled)
                        Text(AppLocalization.text("multiplayer.shareCodeMessage"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity)
                    .subwayPanelBackground()
                }

                if let configuration = coordinator.configuration,
                   let line = catalog.lineByID[configuration.lineID] {
                    HStack {
                        LineIdentityLabel(line: line)
                        Spacer()
                        Text(AppLocalization.text("multiplayer.matchSummary")).foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 0) {
                    ForEach(coordinator.lobbyPlayers) { player in
                        HStack(spacing: 12) {
                            Image(systemName: player.isHost ? "crown.fill" : "person.fill")
                                .foregroundStyle(player.isHost ? .yellow : .secondary)
                                .frame(width: 28)
                            Text(player.nickname).font(.headline)
                            Spacer()
                            Text(connectionLabel(player.connectionState)).font(.caption).foregroundStyle(.secondary)
                            if coordinator.isHost && !player.isHost {
                                Button(AppLocalization.text("multiplayer.removePlayer"), systemImage: "xmark.circle") { coordinator.remove(playerID: player.id) }
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(SubwayTheme.danger)
                            }
                        }
                        .frame(minHeight: 56)
                        if player.id != coordinator.lobbyPlayers.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .subwayPanelBackground()

                if coordinator.isHost {
                    Button {
                        coordinator.startMatch()
                    } label: {
                        Label(AppLocalization.text("common.startGame"), systemImage: "play.fill")
                    }
                    .buttonStyle(SubwayActionButtonStyle(prominent: true))
                    .disabled(!coordinator.canStart)
                } else {
                    Label(AppLocalization.text("multiplayer.waitingForHost"), systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                }

                Button(AppLocalization.text("multiplayer.leaveRoom"), role: .destructive) { coordinator.leave() }
            }
            .padding(.horizontal, AppLayout.pageHorizontal)
            .padding(.vertical, AppLayout.pageVertical)
        }
        .scrollContentBackground(.hidden)
        .background { StationWallView().ignoresSafeArea() }
    }

    private var countdownValue: Int? {
        if case .countdown(let value) = coordinator.screenState { value } else { nil }
    }

    private var result: some View {
        MultiplayerResultView(coordinator: coordinator, catalog: catalog)
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label(AppLocalization.text("multiplayer.failure.title"), systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            VStack(spacing: 12) {
                Button(AppLocalization.text("common.openSettings")) {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(SubwayActionButtonStyle(prominent: true))
                Button(AppLocalization.text("multiplayer.backHome")) { coordinator.leave() }
                    .buttonStyle(SubwayActionButtonStyle(prominent: false))
            }
        }
    }

    private func progress(title: String, message: String) -> some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large)
            Text(title).font(.title2.bold())
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(AppLocalization.text("common.cancel"), role: .cancel) { coordinator.leave() }
        }
        .padding()
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 24)
            Text(title).font(.body.weight(.medium))
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func selectionRow<Content: View>(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 24)
            Text(title).font(.body.weight(.medium))
                .fixedSize()
            Spacer()
            content()
                .frame(minWidth: 112, alignment: .trailing)
                .layoutPriority(1)
        }
        .frame(minHeight: 58)
    }

    private var regions: [Region] { catalog.regions.sorted { $0.sortOrder < $1.sortOrder } }
    private var selectedRegion: Region? { regions.first { $0.id == selectedRegionID } }
    private var lines: [Line] { selectedRegion.map { catalog.lines(in: $0) } ?? [] }
    private var selectedLine: Line? { catalog.lineByID[selectedLineID ?? ""] }
    private var validNickname: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canEnterMultiplayer: Bool { (1...10).contains(validNickname.count) }

    private var navigationTitle: String {
        switch coordinator.screenState {
        case .home: AppLocalization.text("tab.multiplayer")
        case .browsing: AppLocalization.text("multiplayer.nearbyRooms")
        case .lobby: AppLocalization.text("multiplayer.lobby")
        case .matchResult: AppLocalization.text("multiplayer.result.title")
        default: AppLocalization.text("multiplayer.nearbyMatch")
        }
    }

    private func initialize() {
        nickname = settings.first?.multiplayerNickname ?? ""
        selectedRegionID = selectedRegionID ?? regions.first?.id
        selectedLineID = selectedLineID ?? lines.first?.id
        #if DEBUG
        // 마케팅 스크린샷 전용: `-ScreenshotScene multiLobby|multiResult` 런치 인자로 샘플 경기 상태를 주입한다.
        if let scene = UserDefaults.standard.string(forKey: "ScreenshotScene") {
            coordinator.applyScreenshotScene(scene)
        }
        #endif
    }

    private func saveNickname(_ value: String) {
        let trimmed = String(value.prefix(10))
        if nickname != trimmed { nickname = trimmed }
        let record = settings.first ?? AppSettingsRecord()
        if record.modelContext == nil { modelContext.insert(record) }
        record.multiplayerNickname = trimmed
        try? modelContext.save()
    }

    private func recordResultIfNeeded() {
        guard let matchID = coordinator.currentMatchID,
              !recordedMatchIDs.contains(matchID),
              let configuration = coordinator.configuration,
              let player = coordinator.localPlayer else { return }
        recordedMatchIDs.insert(matchID)
        try? ProgressStore.recordMultiplayerMatch(
            regionID: configuration.regionID,
            lineID: configuration.lineID,
            player: player,
            playerCount: coordinator.matchPlayers.count,
            context: modelContext
        )
    }

    private func connectionLabel(_ state: NearbyPlayer.ConnectionState) -> String {
        switch state {
        case .connected: AppLocalization.text("connection.connected")
        case .reconnecting: AppLocalization.text("connection.reconnecting")
        case .forfeited: AppLocalization.text("connection.forfeited")
        }
    }
}

private struct RoomBrowserView: View {
    @ObservedObject var service: NearbyMatchService
    let select: (DiscoveredRoom) -> Void
    let exit: () -> Void

    var body: some View {
        Group {
            if service.discoveredRooms.isEmpty {
                ContentUnavailableView {
                    Label(AppLocalization.text("multiplayer.searching.title"), systemImage: "dot.radiowaves.left.and.right")
                } description: {
                    Text(AppLocalization.text("multiplayer.searching.message"))
                }
            } else {
                List(service.discoveredRooms) { room in
                    Button { select(room) } label: {
                        HStack {
                            Image(systemName: "person.3.fill").foregroundStyle(.tint)
                            Text(room.name).font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 52)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(SubwayTheme.stationSurface)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background { StationWallView().ignoresSafeArea() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(AppLocalization.text("multiplayer.backHome"), systemImage: "chevron.backward", action: exit)
                .buttonStyle(SubwayActionButtonStyle(prominent: false))
                .controlSize(.large)
                .padding(.horizontal, AppLayout.pageHorizontal)
                .padding(.vertical, 12)
        }
    }
}

private struct JoinCodeView: View {
    @Environment(\.dismiss) private var dismiss
    let room: DiscoveredRoom
    @Binding var code: String
    let join: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "lock.fill").font(.system(size: 46)).foregroundStyle(.tint)
                Text(room.name).font(.title2.bold())
                TextField(AppLocalization.text("multiplayer.joinCode.placeholder"), text: $code)
                    .font(.largeTitle.bold().monospacedDigit())
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .padding()
                    .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous)
                            .stroke(SubwayTheme.border, lineWidth: 1)
                    }
                    .onChange(of: code) { _, value in code = String(value.filter(\.isNumber).prefix(4)) }
                Button(AppLocalization.text("multiplayer.join"), action: join)
                    .buttonStyle(SubwayActionButtonStyle(prominent: true))
                    .controlSize(.large)
                    .disabled(code.count != 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SubwayTheme.background.ignoresSafeArea())
            .navigationTitle(AppLocalization.text("multiplayer.joinCode"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(AppLocalization.text("common.cancel")) { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

private struct MultiplayerPlayView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var settings: [AppSettingsRecord]
    @ObservedObject var coordinator: MatchCoordinator
    let catalog: TransitCatalog
    let countdown: Int?
    @State private var answer = ""
    @State private var showRanking = false
    @State private var keyboardPresented = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            if let question = coordinator.currentQuestion,
               let line = catalog.lineByID[question.lineID] {
                VStack(spacing: 0) {
                    HStack {
                        LineIdentityLabel(line: line)
                        Spacer()
                        Text("\(coordinator.roundIndex + 1)/\(coordinator.questions.count)")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(SubwayTheme.ink)
                        Spacer()
                        Button(AppLocalization.text("common.ranking"), systemImage: "list.number") { showRanking = true }
                            .labelStyle(.iconOnly)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, keyboardPresented ? 4 : 12)

                    HStack {
                        CountdownSecondsLabel(
                            text: AppLocalization.format("time.seconds.format", Int(ceil(timeRemaining))),
                            widestText: AppLocalization.format("time.seconds.format", Int(roundDuration)),
                            remaining: timeRemaining
                        )
                        Spacer()
                        Text(AppLocalization.format(
                            "score.pointsAndRank.format",
                            coordinator.localPlayer?.score ?? 0,
                            coordinator.localPlayer?.rank ?? 1
                        ))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(SubwayTheme.ink)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, keyboardPresented ? 6 : 18)

                    // 멀티 점수는 남은 시간에 따라 줄지 않으므로(도착 순서 보너스만 있음) 감점 눈금이 없다.
                    TrainCountdownView(
                        remaining: timeRemaining,
                        duration: roundDuration,
                        color: line.color,
                        detail: line.colorForeground,
                        updateInterval: 0.1
                    )
                    .slidesBetweenQuestions(id: coordinator.roundIndex, reduceMotion: reduceMotion)
                    .animation(slideAnimation, value: coordinator.roundIndex)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)

                    NeighborStationSignView(
                        previous: question.previousStationID.flatMap { catalog.stationByID[$0] },
                        next: question.nextStationID.flatMap { catalog.stationByID[$0] },
                        line: line,
                        compact: keyboardPresented,
                        concealed: countdown != nil,
                        center: signCenter
                    )
                    .padding(.horizontal, AppLayout.pageHorizontal)
                    .slidesBetweenQuestions(id: coordinator.roundIndex, reduceMotion: reduceMotion)
                    .background { StationWallStripe(color: line.color) }
                    .animation(slideAnimation, value: coordinator.roundIndex)
                    .padding(.top, keyboardPresented ? 8 : 28)

                    VStack(spacing: keyboardPresented ? 10 : 18) {
                        Text(AppLocalization.text("game.stationQuestion")).font(.largeTitle.bold())
                        TextField(AppLocalization.text("game.answer.placeholder"), text: $answer)
                            .font(.title3)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 72)
                            .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous)
                                    .stroke(focused ? line.color : SubwayTheme.border, lineWidth: focused ? 2 : 1)
                            }
                            .focused($focused)
                            .disabled(coordinator.localAnswerLocked || coordinator.screenState != .playing)
                            .submitLabel(.done)
                            .onSubmit(submit)
                        Text(feedbackText)
                            .font(coordinator.feedbackIsCorrect ? .largeTitle.bold() : .callout)
                            .foregroundStyle(feedbackColor(line))
                            .multilineTextAlignment(.center)
                            .frame(minHeight: 38)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, keyboardPresented ? 10 : 30)
                    .padding(.bottom, keyboardPresented ? 8 : 24)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { actionBar }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background { StationWallView(showsPlatform: true).ignoresSafeArea() }
        .overlay { countdownOverlay }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: countdown == nil)
        .finalCountdownHaptics(
            remaining: timeRemaining,
            isActive: coordinator.screenState == .playing && !coordinator.localAnswerLocked && (settings.first?.hapticsEnabled ?? true)
        )
        .sheet(isPresented: $showRanking) { RankingSheet(players: coordinator.matchPlayers) }
        .task {
            focused = coordinator.screenState == .playing
            if isSoundEnabled { await SoundPlayer.shared.preload() }
        }
        .onChange(of: coordinator.roundIndex) { _, _ in answer = ""; restoreFocus() }
        .onChange(of: coordinator.screenState) { old, state in
            if state == .playing { restoreFocus() }
            playSound(from: old, to: state)
        }
        .onChange(of: coordinator.localAnswerResultCount) { _, _ in
            playSound(coordinator.feedbackIsCorrect ? .arrival : .brake)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardPresented = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardPresented = false }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: keyboardPresented)
    }

    private var roundDuration: TimeInterval {
        coordinator.configuration?.roundDuration ?? MultiplayerRoomConfiguration.defaultRoundDuration
    }

    /// 카운트다운 중에는 지난 경기의 남은 시간이 보이지 않게 가득 찬 값으로 둔다.
    private var timeRemaining: TimeInterval {
        countdown == nil ? coordinator.timeRemaining : roundDuration
    }

    /// 표지판과 선로만 미끄러진다. 정답 문구와 라운드 숫자는 바로 바뀌어 다음 문제와 겹쳐 보이지 않는다.
    private var slideAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: QuestionStage.Phase.sliding.duration())
    }

    private var signCenter: NeighborStationSignView.Center {
        guard coordinator.screenState == .roundResult else { return .question }
        return .answer(coordinator.revealedAnswer, isCorrect: coordinator.feedbackIsCorrect)
    }

    private var isSoundEnabled: Bool { settings.first?.soundEffectsEnabled ?? true }

    private func playSound(_ effect: SoundEffect) {
        guard isSoundEnabled else { return }
        SoundPlayer.shared.play(effect)
    }

    /// 카운트다운이 끝나면 출발음, 맞히지 못한 채 라운드가 끝나면 시간 초과음을 낸다.
    private func playSound(from old: MatchCoordinator.ScreenState, to new: MatchCoordinator.ScreenState) {
        switch (old, new) {
        case (.countdown, .playing): playSound(.door)
        case (.playing, .roundResult) where !coordinator.feedbackIsCorrect: playSound(.brake)
        default: break
        }
    }

    private var feedbackText: String {
        coordinator.screenState == .roundResult
            ? AppLocalization.format("game.incorrectReveal.format", coordinator.revealedAnswer)
            : coordinator.feedback
    }

    private func feedbackColor(_ line: Line) -> Color {
        coordinator.feedbackIsCorrect || coordinator.screenState == .roundResult ? line.color : .secondary
    }

    @ViewBuilder private var actionBar: some View {
        if let question = coordinator.currentQuestion, let line = catalog.lineByID[question.lineID] {
            GameGlassActionBar(
                color: line.color,
                hintTitle: AppLocalization.text("game.initialHint"),
                hintText: coordinator.hintVisible
                    ? AnswerMatcher.initialConsonants(of: catalog.stationByID[question.targetStationID]?.name ?? "")
                    : nil,
                hintDisabled: coordinator.hintVisible || coordinator.localAnswerLocked || coordinator.screenState != .playing,
                confirmDisabled: AnswerMatcher.normalize(answer).isEmpty || coordinator.localAnswerLocked || coordinator.screenState != .playing,
                onHint: { coordinator.useHint(); restoreFocus() },
                onConfirm: submit
            )
        }
    }

    @ViewBuilder private var countdownOverlay: some View {
        if let countdown {
            ZStack {
                Color.black.opacity(0.25).ignoresSafeArea()
                Text("\(countdown)")
                    .font(.system(size: 92, weight: .bold, design: .rounded))
                    .padding(44)
                    .background(SubwayTheme.stationSurface, in: Circle())
                    .overlay { Circle().stroke(SubwayTheme.border, lineWidth: 1) }
                    .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
            }
            .transition(.opacity)
        }
    }

    private func submit() {
        coordinator.submit(answer)
        answer = ""
        restoreFocus()
    }

    private func restoreFocus() {
        guard !coordinator.localAnswerLocked else { return }
        Task { @MainActor in await Task.yield(); focused = true }
    }
}

private struct RankingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let players: [PlayerMatchState]

    var body: some View {
        NavigationStack {
            List(MultiplayerScoring.ranked(players)) { player in
                HStack {
                    Text("\(player.rank)").font(.title2.bold().monospacedDigit()).frame(width: 36)
                    Text(player.nickname).font(.headline)
                    Spacer()
                    Text(AppLocalization.format("score.points.format", player.score)).monospacedDigit()
                }
            }
            .navigationTitle(AppLocalization.text("multiplayer.currentRanking"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(AppLocalization.text("common.done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct MultiplayerResultView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.subwayAccent) private var accent
    @ObservedObject var coordinator: MatchCoordinator
    let catalog: TransitCatalog

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: coordinator.localPlayer?.rank == 1 ? "trophy.fill" : "flag.checkered")
                    .font(.system(size: 64))
                    .foregroundStyle(coordinator.localPlayer?.rank == 1 ? SubwayTheme.action : SubwayTheme.ink)
                Text(coordinator.localPlayer?.rank == 1
                    ? AppLocalization.text("multiplayer.result.winner")
                    : AppLocalization.text("multiplayer.result.finished"))
                    .font(.largeTitle.bold())
                if let player = coordinator.localPlayer {
                    Text(AppLocalization.format("stats.rankAndScore.format", player.rank, player.score)).font(.title2.bold().monospacedDigit())
                SubwayPanel(accented: true) {
                    VStack(spacing: 10) {
                        LabeledContent(AppLocalization.text("game.correctAnswers"), value: AppLocalization.format("count.items.format", player.correctAnswers))
                        LabeledContent(AppLocalization.text("game.hints"), value: AppLocalization.format("count.times.format", player.hintsUsed))
                        LabeledContent(AppLocalization.text("game.wrongAnswers"), value: AppLocalization.format("count.times.format", player.wrongAnswers))
                    }
                    .padding(18)
                }
                }
                VStack(spacing: 12) {
                    ForEach(MultiplayerScoring.ranked(coordinator.matchPlayers)) { player in
                        HStack {
                            Text(AppLocalization.format("rank.position.format", player.rank)).font(.headline).frame(width: 48, alignment: .leading)
                            Text(player.nickname)
                            Spacer()
                            Text(AppLocalization.format("score.points.format", player.score)).monospacedDigit()
                        }
                    }
                }
                .padding(20)
                .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous)
                        .stroke(SubwayTheme.border, lineWidth: 1)
                }

                Button {
                    coordinator.requestRematch()
                } label: {
                    Label(coordinator.isHost
                        ? AppLocalization.text("multiplayer.rematch.sameRoom")
                        : AppLocalization.text("multiplayer.rematch.request"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SubwayActionButtonStyle(prominent: true))
                .disabled(coordinator.rematchRequested && !coordinator.isHost)

                Button(AppLocalization.text("common.leave")) { coordinator.leave() }
                    .buttonStyle(SubwayActionButtonStyle(prominent: false))
            }
            .padding(24)
        }
        .scrollContentBackground(.hidden)
        .background { StationWallView().ignoresSafeArea() }
        // 폭죽은 불투명 배경에 가려지지 않도록 콘텐츠 위에 겹치되, 터치와 VoiceOver에는 관여하지 않는다.
        .overlay {
            if coordinator.localPlayer?.rank == 1 {
                CelebrationFireworksView(color: accent.color, reduceMotion: reduceMotion)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
