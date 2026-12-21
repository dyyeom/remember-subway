import SwiftData
import SwiftUI
import UIKit

struct SinglePlayerChallengeHomeView: View {
    @EnvironmentObject private var catalogStore: TransitCatalogStore
    @EnvironmentObject private var gameCenter: GameCenterService
    @Query(sort: \SinglePlayerBestRecord.updatedAt, order: .reverse) private var bestRecords: [SinglePlayerBestRecord]
    @Query private var settings: [AppSettingsRecord]
    @Binding var showSettings: Bool
    @Binding var showStats: Bool
    @State private var selectedRegionID: String?
    @State private var selectedLineID: String?
    /// 첫 실행 노선 칩 코치마크를 이미 닫았는지(노선을 한 번 바꾸거나 ✕). 기기별 1회라 SwiftData 대신 UserDefaults에 둔다.
    @AppStorage("coachmark.lineChips.dismissed") private var lineChipCoachmarkDismissed = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let selectedRegion {
                    DailyChallengeHomeCard(catalog: catalogStore.catalog, region: selectedRegion)
                }
                SubwayHomeHeader(
                    symbol: "trophy.fill",
                    title: AppLocalization.text("single.home.title"),
                    message: scoreDescription
                )
                VStack(alignment: .leading, spacing: 0) {
                    Label(AppLocalization.text("single.region.label"), systemImage: "map")
                        .font(.headline)
                        .foregroundStyle(SubwayTheme.ink)
                        .frame(minHeight: 44)

                    RegionSegmentedControl(
                        title: AppLocalization.text("single.region.label"),
                        regions: regions,
                        selection: $selectedRegionID
                    )

                    Divider().padding(.vertical, 12)

                    LineChipPicker(
                        lines: lines,
                        selection: $selectedLineID,
                        includesAllLines: true,
                        scrollResetKey: selectedRegionID,
                        showsCoachmark: coachmarkBinding
                    ) {
                        Label(AppLocalization.text("single.line.label"), systemImage: "tram.fill")
                            .font(.headline)
                            .foregroundStyle(SubwayTheme.ink)
                    }
                }
                .padding(.horizontal, SubwayTheme.selectionCardInset)
                .padding(.top, 6)
                .padding(.bottom, 16)
                .subwayPanelBackground()
                SubwayPanel(accented: true) {
                    VStack(spacing: 12) {
                    LabeledContent(
                        AppLocalization.text("single.myBestScore"),
                        value: AppLocalization.format("score.points.format", currentBest)
                    )
                    LabeledContent(
                        AppLocalization.text("settings.gameCenter.section"),
                        value: gameCenter.isAuthenticated
                            ? AppLocalization.text("gameCenter.signedIn")
                            : AppLocalization.text("gameCenter.signedOut")
                    )
                    }
                    .padding(18)
                }
                if gameCenter.isAuthenticated {
                    Button(AppLocalization.format("single.ranking.format", challengeName), systemImage: "list.number") {
                        gameCenter.showLeaderboard(id: leaderboardID)
                    }
                        .buttonStyle(SubwayActionButtonStyle(prominent: false))
                }
            }
            .padding(.horizontal, AppLayout.pageHorizontal)
            .padding(.vertical, AppLayout.pageVertical)
        }
        .scrollContentBackground(.hidden)
        .background { StationWallView().ignoresSafeArea() }
        // 시작 버튼은 탭 바 바로 위에 고정해 작은 화면에서도 첫 화면에 보이게 한다.
        .subwayBottomActionBar { startButton }
        .navigationTitle(AppLocalization.text("tab.singlePlayer"))
        .toolbar {
            AppToolbar(
                showStats: $showStats,
                showSettings: $showSettings,
            )
        }
        // 노선(또는 전체 노선)을 고르는 즉시 화면 전체 강조색이 바뀐다.
        .animatedSubwayAccent(SubwayAccent(line: selectedLine), hapticsEnabled: settings.first?.hapticsEnabled ?? true)
        .task {
            if selectedRegionID == nil { selectedRegionID = regions.first?.id }
        }
        .onChange(of: selectedRegionID) { _, _ in selectedLineID = nil }
    }

    @ViewBuilder private var startButton: some View {
        if let selectedRegion {
            NavigationLink {
                SinglePlayerChallengePlayView(
                    catalog: catalogStore.catalog,
                    region: selectedRegion,
                    challengeLine: selectedLine
                )
            } label: {
                Label(AppLocalization.format("single.startChallenge.format", challengeName), systemImage: "play.fill")
            }
            .buttonStyle(SubwayActionButtonStyle(prominent: true))
        }
    }

    private var coachmarkBinding: Binding<Bool> {
        Binding(
            get: { !lineChipCoachmarkDismissed },
            set: { lineChipCoachmarkDismissed = !$0 }
        )
    }

    private var regions: [Region] {
        catalogStore.catalog.regions.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var selectedRegion: Region? {
        regions.first { $0.id == selectedRegionID }
    }

    private var lines: [Line] {
        selectedRegion.map { catalogStore.catalog.lines(in: $0) } ?? []
    }

    private var selectedLine: Line? {
        catalogStore.catalog.lineByID[selectedLineID ?? ""]
    }

    private var scopeID: String {
        selectedLineID.map { "line:\($0)" } ?? "region:\(selectedRegionID ?? "unknown")"
    }

    private var leaderboardID: String {
        GameCenterService.singlePlayerLeaderboardID(regionID: selectedRegionID ?? "unknown", lineID: selectedLineID)
    }

    private var challengeName: String {
        selectedLine?.name
            ?? selectedRegion.map { AppLocalization.format("single.regionAll.format", $0.name) }
            ?? AppLocalization.text("single.allLines")
    }

    private var pointsPerCorrectAnswer: Int {
        SinglePlayerQuestionFactory.pointsPerCorrectAnswer(
            catalog: catalogStore.catalog,
            lineID: selectedLineID
        )
    }

    private var scoreDescription: String {
        AppLocalization.format(
            "single.scoreDescription.format",
            pointsPerCorrectAnswer,
            pointsPerCorrectAnswer / 2
        )
    }

    private var currentBest: Int {
        // 문제 풀 버전이 바뀌어도 같은 범위의 최고 기록을 이어서 보여 준다.
        ProgressStore.bestScore(scopeID: scopeID, in: bestRecords)
    }
}

struct SinglePlayerChallengePlayView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var gameCenter: GameCenterService
    @Query private var settings: [AppSettingsRecord]
    @Query private var dailyRecords: [DailyChallengeRecord]
    @StateObject private var session: SinglePlayerSession
    /// 오늘의 10역 공식 기록. 준비 팝업에서 `시작`을 누르는 순간 만든다.
    @State private var dailyRecord: DailyChallengeRecord?
    @State private var answer = ""
    @State private var feedback = ""
    @State private var feedbackKind = SinglePlayerFeedbackKind.neutral
    @State private var feedbackColor = Color.secondary
    @State private var didRecord = false
    @State private var resultStatus = SinglePlayerResultStatus.saving
    @State private var keyboardPresented = false
    @State private var isPreparing = true
    @State private var isStarting = false
    @State private var preparationCountdown = 3
    /// 문제 시간, 정답 공개, 표지판 전환을 차례로 진행하는 작업.
    @State private var stageTask: Task<Void, Never>?
    @State private var preparationTask: Task<Void, Never>?
    @State private var timeRemaining = SinglePlayerSession.roundDuration
    @State private var stage = QuestionStage()
    /// 표지판에 보이는 문제. 정답이면 세션이 먼저 다음 문제로 넘어가므로 전환이 시작될 때까지 직전 문제를 붙들어 둔다.
    @State private var displayedQuestion: SinglePlayerQuestion?
    /// 문제가 바뀔 때마다 늘어나는 표지판 번호.
    @State private var signID = 0
    @State private var showStopConfirmation = false
    @State private var focused = false
    let poolVersion: String
    let catalog: TransitCatalog
    let region: Region
    let challengeLine: Line?
    let scopeID: String
    let leaderboardID: String
    /// 오늘의 10역이면 그날의 한국 시간 날짜 키. nil이면 일반 싱글플레이 도전이다.
    let dailyDateKey: String?

    /// 지역·노선 상시 도전.
    init(catalog: TransitCatalog, region: Region, challengeLine: Line? = nil) {
        self.catalog = catalog
        self.region = region
        self.challengeLine = challengeLine
        dailyDateKey = nil
        scopeID = challengeLine.map { "line:\($0.id)" } ?? "region:\(region.id)"
        leaderboardID = GameCenterService.singlePlayerLeaderboardID(regionID: region.id, lineID: challengeLine?.id)
        poolVersion = catalog.challengePoolVersion
        let points = SinglePlayerQuestionFactory.pointsPerCorrectAnswer(
            catalog: catalog,
            lineID: challengeLine?.id
        )
        _session = StateObject(wrappedValue: SinglePlayerSession(
            questions: SinglePlayerQuestionFactory.questions(
                catalog: catalog,
                regionID: region.id,
                lineID: challengeLine?.id
            ),
            pointsPerCorrectAnswer: points
        ))
    }

    /// 오늘의 10역: 그날 지역의 고정 10문제를 하트 없이 끝까지 푼다.
    init(catalog: TransitCatalog, region: Region, dailyDateKey: String) {
        self.catalog = catalog
        self.region = region
        challengeLine = nil
        self.dailyDateKey = dailyDateKey
        scopeID = "daily:\(region.id)"
        leaderboardID = GameCenterService.dailyLeaderboardID(regionID: region.id)
        poolVersion = catalog.challengePoolVersion
        _session = StateObject(wrappedValue: SinglePlayerSession(
            questions: DailyChallenge.questions(catalog: catalog, regionID: region.id, dateKey: dailyDateKey),
            questionLimit: DailyChallenge.questionCount
        ))
    }

    private var isDaily: Bool { dailyDateKey != nil }

    private var dailyTitle: String {
        DailyChallenge.title(dateKey: dailyDateKey ?? "", regionName: region.name)
    }

    var body: some View {
        ScrollView {
            if let question = displayedQuestion ?? session.current, let line = currentLine {
                VStack(spacing: 0) {
                    HStack {
                        LineIdentityLabel(line: line)
                        Spacer()
                        Text(AppLocalization.format("score.points.format", session.score))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(SubwayTheme.ink)
                        Spacer()
                        if let limit = session.questionLimit {
                            Text(AppLocalization.format("daily.progress.format", min(questionNumber, limit), limit))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(SubwayTheme.ink)
                                .accessibilityLabel(AppLocalization.format("daily.progress.accessibility.format", min(questionNumber, limit), limit))
                        } else {
                            LivesView(lives: session.lives)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, layout.statusTop)

                    if isDaily {
                        // 회차·지역은 내비게이션 제목에 있으므로 여기서는 결과 칸만 보여 준다.
                        DailyMarksRow(marks: session.marks, total: session.questionLimit ?? DailyChallenge.questionCount)
                            .padding(.top, layout.contextTop)
                    } else {
                        Text(AppLocalization.format(
                            "single.challengeTitle.format",
                            challengeLine?.name ?? AppLocalization.format("single.regionAll.format", region.name)
                        ))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.top, layout.contextTop)
                    }

                    HStack(spacing: 12) {
                        CountdownSecondsLabel(
                            text: AppLocalization.format("time.secondsPrecise.format", timeRemaining),
                            widestText: AppLocalization.format("time.secondsPrecise.format", SinglePlayerSession.roundDuration),
                            remaining: timeRemaining
                        )
                        .foregroundStyle(timeRemaining <= 5 ? SubwayTheme.danger : SubwayTheme.ink)

                        TrainCountdownView(
                            remaining: timeRemaining,
                            duration: SinglePlayerSession.roundDuration,
                            color: timeRemaining <= 5 ? SubwayTheme.danger : line.color,
                            detail: timeRemaining <= 5 ? .white : line.colorForeground,
                            tickRemaining: SinglePlayerSession.fullScoreRemainingTime,
                            updateInterval: Self.tickInterval
                        )
                        .slidesBetweenQuestions(id: signID, reduceMotion: reduceMotion)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, keyboardPresented ? 6 : 12)

                    NeighborStationSignView(
                        previous: question.previous,
                        next: question.next,
                        line: line,
                        compact: keyboardPresented,
                        center: signCenter(for: question)
                    )
                    .padding(.horizontal, AppLayout.pageHorizontal)
                    .slidesBetweenQuestions(id: signID, reduceMotion: reduceMotion)
                    .background { StationWallStripe(color: line.color) }
                    .padding(.top, layout.signTop)

                    VStack(spacing: layout.promptSpacing) {
                        promptFeedbackView
                        answerField
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, layout.promptTop)
                    .padding(.bottom, layout.promptBottom)
                }
            } else {
                EmptyStateView(
                    title: AppLocalization.text("single.noQuestions.title"),
                    message: AppLocalization.text("single.noQuestions.message"),
                    symbol: "questionmark.folder"
                )
                    .padding()
            }
        }
        .blur(radius: showStopConfirmation ? 3 : 0)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .accessibilityHidden(isPreparing || showStopConfirmation)
        .background { StationWallView(showsPlatform: true).ignoresSafeArea() }
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .navigationTitle(isDaily ? dailyTitle : AppLocalization.text("single.challenge"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        // 준비·플레이·결과 내내 하단 탭 바를 숨겨 게임 화면에 집중하게 한다. 홈으로 돌아가면 다시 보인다.
        .toolbarVisibility(.hidden, for: .tabBar)
        .subwayAccent(playAccent)
        // 시스템 뒤로 버튼과 엣지 스와이프를 막아 진행 중 이탈은 `중단` 확인 팝업으로만 하게 한다.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if isPreparing {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        leaveBeforeStart()
                    } label: {
                        Label(AppLocalization.text("common.back"), systemImage: "chevron.backward")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    presentStopConfirmation()
                } label: {
                    Label(
                        AppLocalization.text("single.stopChallenge"),
                        systemImage: "xmark.circle"
                    )
                }
                .disabled(isPreparing || session.isFinished)
                .accessibilityHint(AppLocalization.text("single.stopChallenge.hint"))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            updateKeyboardLayout(presented: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            updateKeyboardLayout(presented: false)
        }
        .onChange(of: session.isFinished) { _, finished in if finished { finish() } }
        // 오늘의 10역은 문제마다 진행을 저장해, 도중에 앱이 종료돼도 다음 실행 때 남은 문제만 오답으로 마감한다.
        .onChange(of: session.marks) { _, marks in
            guard let dailyRecord, !session.isFinished else { return }
            try? ProgressStore.saveDailyProgress(dailyRecord, score: session.score, marks: marks, completed: false, context: modelContext)
        }
        .finalCountdownHaptics(
            remaining: timeRemaining,
            isActive: stage.acceptsAnswer && !isPreparing && (settings.first?.hapticsEnabled ?? true)
        )
        .task { if isSoundEnabled { await SoundPlayer.shared.preload() } }
        .onDisappear {
            stageTask?.cancel()
            preparationTask?.cancel()
        }
        .overlay {
            if isPreparing {
                preparationOverlay
            } else if session.isFinished {
                resultOverlay
            } else if showStopConfirmation {
                stopConfirmationOverlay
            }
        }
    }

    private static let tickInterval: TimeInterval = 0.05

    private var isSoundEnabled: Bool { settings.first?.soundEffectsEnabled ?? true }

    /// 표지판에 보이는 문제 번호. 정답 도장이 찍힌 동안 세션은 이미 다음 문제에 가 있다.
    private var questionNumber: Int {
        stage.phase == .correctReveal ? session.index : session.index + 1
    }

    private func signCenter(for question: SinglePlayerQuestion) -> NeighborStationSignView.Center {
        switch stage.phase {
        case .correctReveal: .answer(question.target.name, isCorrect: true)
        case .incorrectReveal: .answer(question.target.name, isCorrect: false)
        case .asking, .sliding: .question
        }
    }

    private var currentLine: Line? {
        (displayedQuestion ?? session.current).flatMap { catalog.lineByID[$0.lineID] }
    }

    /// 현재 문제 노선 색. 문제가 없을 때는 도전 노선(전체 노선이면 딥 틸)으로 대신한다.
    private var playAccent: SubwayAccent {
        SubwayAccent(line: currentLine ?? challengeLine)
    }

    private var layout: GamePlayLayoutMetrics {
        keyboardPresented ? .keyboardPresented : .regular
    }

    private var answerField: some View {
        AnswerTextField(
            text: $answer,
            isFocused: $focused,
            placeholder: AppLocalization.text("game.answer.placeholder"),
            tint: playAccent.emphasis,
            isEnabled: (!session.isRevealingIncorrectAnswer || focused) && !session.isPaused,
            onSubmit: submit
        )
            .padding(.horizontal, 20)
            .frame(minHeight: 72)
            .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous)
                    .stroke(focused ? playAccent.color : SubwayTheme.border, lineWidth: focused ? 2 : 1)
            }
    }

    private var actionBar: some View {
        GameGlassActionBar(
            color: playAccent.color,
            hintTitle: AppLocalization.text("game.initialHint"),
            hintText: session.hintVisible ? session.hint : nil,
            hintDisabled: session.hintVisible || session.isFinished || session.isRevealingIncorrectAnswer || session.isPaused,
            confirmDisabled: AnswerMatcher.normalize(answer).isEmpty || session.isFinished || !stage.acceptsAnswer,
            // 전환은 아주 짧으므로 힌트 버튼을 흐리게 깜빡이지 않고 누름만 무시한다.
            onHint: { if stage.acceptsAnswer { session.useHint() } },
            onConfirm: submit
        )
    }

    private var preparationOverlay: some View {
        ZStack {
            StationWallView(showsPlatform: true)
                .overlay { Color.black.opacity(0.04) }
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Text(isDaily ? AppLocalization.text("daily.preparation.eyebrow") : AppLocalization.text("single.preparation.eyebrow"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SubwayTheme.muted)

                Text(isDaily ? AppLocalization.text("daily.preparation.title") : AppLocalization.text("single.preparation.title"))
                    .font(.title2.bold())
                    .foregroundStyle(SubwayTheme.ink)
                    .multilineTextAlignment(.center)

                Text(isDaily ? AppLocalization.text("daily.preparation.message") : AppLocalization.text("single.preparation.message"))
                    .font(isDaily ? .body : .title3.weight(.semibold))
                    .foregroundStyle(isDaily ? SubwayTheme.muted : SubwayTheme.ink)
                    .multilineTextAlignment(.center)

                Button(action: beginPreparation) {
                    Text(isStarting
                        ? "\(preparationCountdown)"
                        : AppLocalization.text("single.preparation.start"))
                        .font(isStarting ? .title2.bold().monospacedDigit() : .headline.weight(.bold))
                        .foregroundStyle(
                            isStarting
                                ? Color.secondary
                                : playAccent.foreground
                        )
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(
                            isStarting
                                ? Color.gray.opacity(0.28)
                                : playAccent.color,
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isStarting)
                .accessibilityLabel(isStarting
                    ? AppLocalization.format("single.preparation.countdown.format", preparationCountdown)
                    : AppLocalization.text("single.preparation.start"))
            }
            .padding(28)
            .frame(maxWidth: 342)
            .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous)
                    .stroke(playAccent.color, lineWidth: 2)
            }
            .padding(.horizontal, AppLayout.pageHorizontal)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var stopConfirmationOverlay: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(spacing: 16) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(playAccent.emphasis)
                    .accessibilityHidden(true)

                Text(AppLocalization.text("single.stopConfirmation.title"))
                    .font(.title2.bold())
                    .foregroundStyle(SubwayTheme.ink)
                    .multilineTextAlignment(.center)

                Text(isDaily ? AppLocalization.text("daily.stopConfirmation.message") : AppLocalization.text("single.stopConfirmation.message"))
                    .font(.body)
                    .foregroundStyle(SubwayTheme.muted)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button {
                        resumeChallenge()
                    } label: {
                        Text(AppLocalization.text("single.stopConfirmation.continue"))
                    }
                    .buttonStyle(SubwayActionButtonStyle(color: SubwayTheme.ink, prominent: false))

                    Button {
                        stopChallenge()
                    } label: {
                        Text(AppLocalization.text("single.stopConfirmation.stop"))
                    }
                    .buttonStyle(SubwayActionButtonStyle(color: SubwayTheme.danger, prominent: true))
                }
            }
            .padding(24)
            .frame(maxWidth: 342)
            .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous)
                    .stroke(playAccent.color, lineWidth: 2)
            }
            .padding(.horizontal, AppLayout.pageHorizontal)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    private func presentStopConfirmation() {
        guard !isPreparing, !session.isFinished, !showStopConfirmation else { return }
        focused = false
        // 확인 팝업이 떠 있는 동안 문제 시간이든 표지판 전환이든 남은 시간을 보존한 채 멈춘다.
        stageTask?.cancel()
        stage.pause(at: Date())
        timeRemaining = stage.timeRemaining(at: Date())
        session.pause()
        showStopConfirmation = true
    }

    private func resumeChallenge() {
        showStopConfirmation = false
        session.resume()
        stage.resume(at: Date())
        runStage()
        restoreAnswerFocus()
    }

    /// 시작 전 준비 단계에서는 기록할 진행 상황이 없으므로 확인 없이 나간다.
    private func leaveBeforeStart() {
        guard isPreparing else { return }
        preparationTask?.cancel()
        dismiss()
    }

    private func stopChallenge() {
        stageTask?.cancel()
        preparationTask?.cancel()
        showStopConfirmation = false
        guard isDaily else {
            dismiss()
            return
        }
        // 오늘의 10역은 연습 재도전이 없으므로 남은 문제를 오답으로 채워 기록을 마감하고 결과를 보여 준다.
        feedback = ""
        answer = ""
        session.finishRemainingAsWrong()
    }

    private func beginPreparation() {
        guard isPreparing, !isStarting else { return }
        if let dailyDateKey {
            // 시작하는 순간 오늘 기록을 잠근다. 이미 기록이 있으면(다른 화면에서 이미 도전) 다시 풀 수 없다.
            do {
                guard let record = try ProgressStore.startDailyChallenge(
                    dateKey: dailyDateKey,
                    regionID: region.id,
                    poolVersion: poolVersion,
                    context: modelContext
                ) else {
                    dismiss()
                    return
                }
                dailyRecord = record
            } catch {
                // 저장에 실패해도 게임은 진행하고 결과 화면에서 저장 실패를 알린다.
                dailyRecord = nil
            }
        }
        isStarting = true
        preparationTask?.cancel()
        preparationTask = Task { @MainActor in
            for value in stride(from: 3, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                preparationCountdown = value
                impact(.warning)
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            isPreparing = false
            isStarting = false
            preparationTask = nil
            playSound(.door)
            startFirstQuestion()
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            focused = true
        }
    }

    private func submit() {
        // 전환 중 제출은 무시하되 입력한 글자와 키보드는 그대로 둔다.
        guard stage.acceptsAnswer else {
            restoreAnswerFocus()
            return
        }
        let submittedQuestion = session.current
        let submittedLine = submittedQuestion.flatMap { catalog.lineByID[$0.lineID] }
        let result = session.submit(answer, remainingTime: timeRemaining)
        guard result != .ignored else { return }
        switch result {
        case .correct:
            // 역 이름은 표지판에 찍히므로 문구에는 넣지 않는다. 다음 문제와 직전 정답이 함께 보이지 않는다.
            feedback = AppLocalization.text("game.correct")
            feedbackKind = .correct
            feedbackColor = submittedLine?.color ?? playAccent.color
            answer = ""
            impact(.success)
            playSound(.arrival)
            UIAccessibility.post(notification: .announcement, argument: AppLocalization.format(
                "game.correct.format",
                submittedQuestion?.target.name ?? AppLocalization.text("station.nameFallback")
            ))
            if session.isFinished {
                stageTask?.cancel()
            } else {
                stage.enter(.correctReveal, at: Date(), reduceMotion: reduceMotion)
            }
        case .incorrect:
            revealIncorrectAnswer(submittedQuestion, timedOut: false)
            UIAccessibility.post(notification: .announcement, argument: feedback)
        case .ignored: break
        }
        if !session.isRevealingIncorrectAnswer { restoreAnswerFocus() }
    }

    private var promptFeedbackView: some View {
        Group {
            if feedback.isEmpty {
                Text(AppLocalization.text("game.stationQuestion"))
                    .font(.largeTitle.bold())
            } else {
                Text(feedback)
                    .font(feedbackKind == .correct ? .largeTitle.bold() : .title2.bold())
                    .foregroundStyle(feedbackColor)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.72)
                    .id(feedback)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.82).combined(with: .opacity))
            }
        }
        .frame(minHeight: 30)
        .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.28), value: feedback)
    }

    private func impact(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard settings.first?.hapticsEnabled ?? true else { return }
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }

    private func playSound(_ effect: SoundEffect) {
        guard isSoundEnabled else { return }
        SoundPlayer.shared.play(effect)
    }

    private func restoreAnswerFocus() {
        guard !session.isFinished, !session.isRevealingIncorrectAnswer, !session.isPaused else { return }
        Task { @MainActor in
            await Task.yield()
            focused = true
        }
    }

    private func updateKeyboardLayout(presented: Bool) {
        guard keyboardPresented != presented else { return }
        guard !reduceMotion else {
            keyboardPresented = presented
            return
        }
        withAnimation(.easeOut(duration: 0.25)) {
            keyboardPresented = presented
        }
    }

    private func startFirstQuestion() {
        displayedQuestion = session.current
        signID += 1
        stage.enter(.asking, at: Date())
        runStage()
    }

    /// 현재 단계의 시계를 따라가다가 끝나면 다음 단계로 넘긴다. 일시정지하면 작업을 취소하고 재개할 때 다시 부른다.
    private func runStage() {
        stageTask?.cancel()
        guard session.current != nil, !session.isFinished, !session.isPaused else { return }
        stageTask = Task { @MainActor in
            while !Task.isCancelled, !session.isFinished {
                let now = Date()
                timeRemaining = stage.timeRemaining(at: now)
                let phaseRemaining = stage.phaseRemaining(at: now)
                if stage.phase == .incorrectReveal, phaseRemaining <= QuestionStage.keyboardLead, !session.finishesAfterReveal {
                    focused = true
                }
                if phaseRemaining <= 0 {
                    completePhase()
                } else {
                    try? await Task.sleep(for: .seconds(min(Self.tickInterval, phaseRemaining)))
                }
            }
        }
    }

    private func completePhase() {
        switch stage.phase {
        case .asking:
            timeExpired()
        case .correctReveal:
            slideToNextQuestion()
        case .incorrectReveal:
            session.continueAfterIncorrectAnswer()
            if session.isFinished {
                feedback = ""
            } else {
                slideToNextQuestion()
            }
        case .sliding:
            feedback = ""
            feedbackKind = .neutral
            stage.enter(.asking, at: Date())
        }
    }

    private func timeExpired() {
        let expiredQuestion = session.current
        guard session.expireCurrentQuestion() == .incorrect else { return }
        revealIncorrectAnswer(expiredQuestion, timedOut: true)
        UIAccessibility.post(notification: .announcement, argument: feedback)
    }

    private func revealIncorrectAnswer(_ question: SinglePlayerQuestion?, timedOut: Bool) {
        let targetName = question?.target.name ?? AppLocalization.text("station.nameFallback")
        feedback = timedOut
            ? AppLocalization.format("game.timeoutReveal.format", targetName)
            : AppLocalization.format("game.incorrectReveal.format", targetName)
        feedbackKind = .incorrect
        feedbackColor = SubwayTheme.danger
        answer = ""
        focused = false
        impact(.error)
        playSound(.brake)
        stage.enter(.incorrectReveal, at: Date())
    }

    /// 다음 문제의 표지판을 들여보낸다. 문제 시간은 전환이 끝난 뒤에 흐르기 시작한다.
    private func slideToNextQuestion() {
        if feedbackKind == .incorrect { feedback = "" }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: QuestionStage.Phase.sliding.duration())) {
            stage.enter(.sliding, at: Date(), reduceMotion: reduceMotion)
            displayedQuestion = session.current
            signID += 1
        }
        restoreAnswerFocus()
    }

    private func finish() {
        guard !didRecord else { return }
        didRecord = true
        if let dailyDateKey {
            finishDaily(dateKey: dailyDateKey)
            return
        }
        let update: ProgressStore.SinglePlayerRecordUpdate
        do {
            update = try ProgressStore.recordSinglePlayer(
                score: session.score,
                poolVersion: poolVersion,
                scopeID: scopeID,
                leaderboardID: leaderboardID,
                context: modelContext
            )
        } catch {
            resultStatus = .saveFailed
            return
        }

        guard update.didImproveBest else {
            resultStatus = session.score == 0 ? .zeroScore : .bestUnchanged
            return
        }
        guard gameCenter.isAuthenticated else {
            resultStatus = .waitingForGameCenter
            return
        }

        resultStatus = .submitting
        Task {
            if await gameCenter.submitSinglePlayer(score: update.record.bestScore, leaderboardID: leaderboardID) {
                update.record.pendingSubmission = false
                try? modelContext.save()
                resultStatus = .submitted
            } else {
                resultStatus = .submissionFailed
            }
        }
    }

    private func finishDaily(dateKey: String) {
        focused = false
        guard let dailyRecord else {
            resultStatus = .saveFailed
            return
        }
        do {
            try ProgressStore.saveDailyProgress(
                dailyRecord,
                score: session.score,
                marks: session.marks,
                completed: true,
                context: modelContext
            )
        } catch {
            resultStatus = .saveFailed
            return
        }
        guard dailyRecord.pendingSubmission else {
            resultStatus = .zeroScore
            return
        }
        // 일일 리더보드는 그날이 지나면 닫힌다. 자정을 넘겨 끝났다면 전송하지 않는다.
        guard dateKey == DailyChallenge.dateKey(for: .now) else {
            dailyRecord.pendingSubmission = false
            try? modelContext.save()
            resultStatus = .dailyClosed
            return
        }
        guard gameCenter.isAuthenticated else {
            resultStatus = .dailyWaitingForGameCenter
            return
        }
        resultStatus = .submitting
        Task {
            if await gameCenter.submitSinglePlayer(score: dailyRecord.score, leaderboardID: leaderboardID) {
                dailyRecord.pendingSubmission = false
                try? modelContext.save()
                resultStatus = .dailySubmitted
            } else {
                resultStatus = .dailySubmissionFailed
            }
        }
    }

    @ViewBuilder private var resultOverlay: some View {
        if isDaily {
            dailyResultView
        } else {
            singleResultOverlay
        }
    }

    private var dailyResultView: some View {
        let marks = session.marks
        let todayKey = DailyChallenge.dateKey(for: .now)
        let streak = DailyChallenge.currentStreak(
            playedDateKeys: ProgressStore.playedDailyDateKeys(dailyRecords),
            todayKey: todayKey
        )
        let questions = Array(session.questions.prefix(marks.count))
        return ScrollView {
            VStack(spacing: 18) {
                Text(dailyTitle)
                    .font(.headline)
                    .foregroundStyle(SubwayTheme.muted)
                Text(AppLocalization.format("score.points.format", session.score))
                    .font(.largeTitle.bold().monospacedDigit())
                    .foregroundStyle(SubwayTheme.ink)
                DailyMarksRow(marks: marks, total: session.questionLimit ?? DailyChallenge.questionCount, size: 22)
                if streak > 0 {
                    Text(AppLocalization.format("daily.streak.format", streak))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(SubwayTheme.ink)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(zip(questions.indices, questions)), id: \.0) { index, question in
                        DailyChallengeResultRow(
                            number: index + 1,
                            question: question,
                            mark: marks[index],
                            lineColor: catalog.lineByID[question.lineID]?.color ?? playAccent.color
                        )
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous)
                        .stroke(SubwayTheme.border, lineWidth: 1)
                }
                Text(resultStatus.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    ShareLink(item: DailyChallenge.shareText(
                        dateKey: dailyDateKey ?? todayKey,
                        regionName: region.name,
                        marks: marks,
                        score: session.score,
                        streak: streak
                    )) {
                        Label(AppLocalization.text("daily.share"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(SubwayActionButtonStyle(color: playAccent.color, prominent: true))
                    if gameCenter.isAuthenticated {
                        Button(AppLocalization.text("daily.ranking"), systemImage: "list.number") {
                            gameCenter.showLeaderboard(id: leaderboardID)
                        }
                        .buttonStyle(SubwayActionButtonStyle(color: playAccent.color, prominent: false))
                    }
                }
                Button(AppLocalization.text("common.finish"), systemImage: "checkmark") { dismiss() }
                    .buttonStyle(SubwayActionButtonStyle(color: SubwayTheme.ink, prominent: false))
            }
            .padding(.horizontal, AppLayout.pageHorizontal)
            .padding(.vertical, AppLayout.pageVertical)
        }
        .scrollContentBackground(.hidden)
        .background { StationWallView().ignoresSafeArea() }
    }

    private var singleResultOverlay: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "trophy.fill").font(.system(size: 54)).foregroundStyle(SubwayTheme.action)
                Text(AppLocalization.text("single.result.title")).font(.title.bold())
                Text(AppLocalization.format("score.points.format", session.score)).font(.largeTitle.bold().monospacedDigit())
                Text(resultStatus.message)
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(AppLocalization.text("single.tryAgain"), systemImage: "arrow.clockwise") { restart() }
                    .buttonStyle(SubwayActionButtonStyle(color: playAccent.color, prominent: true))
                Button(AppLocalization.text("common.finish"), systemImage: "checkmark") { dismiss() }
                    .buttonStyle(SubwayActionButtonStyle(color: playAccent.color, prominent: false))
            }
            .padding(28)
            .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SubwayTheme.stationCornerRadius, style: .continuous)
                    .stroke(SubwayTheme.border, lineWidth: 1)
            }
            .padding()
        }
    }

    private func restart() {
        didRecord = false
        resultStatus = .saving
        answer = ""
        feedback = ""
        feedbackKind = .neutral
        session.restart()
        playSound(.door)
        startFirstQuestion()
        restoreAnswerFocus()
    }
}

enum SinglePlayerResultStatus: Equatable {
    case saving
    case zeroScore
    case bestUnchanged
    case waitingForGameCenter
    case submitting
    case submitted
    case submissionFailed
    case saveFailed
    case dailyWaitingForGameCenter
    case dailySubmitted
    case dailySubmissionFailed
    /// 자정을 넘겨 끝나 그날 일일 리더보드가 이미 닫혔다.
    case dailyClosed

    var message: String {
        switch self {
        case .saving: AppLocalization.text("single.result.saving")
        case .zeroScore: AppLocalization.text("single.result.zeroScore")
        case .bestUnchanged: AppLocalization.text("single.result.bestUnchanged")
        case .waitingForGameCenter: AppLocalization.text("single.result.waitingForGameCenter")
        case .submitting: AppLocalization.text("single.result.submitting")
        case .submitted: AppLocalization.text("single.result.submitted")
        case .submissionFailed: AppLocalization.text("single.result.submissionFailed")
        case .saveFailed: AppLocalization.text("single.result.saveFailed")
        case .dailyWaitingForGameCenter: AppLocalization.text("daily.result.waitingForGameCenter")
        case .dailySubmitted: AppLocalization.text("daily.result.submitted")
        case .dailySubmissionFailed: AppLocalization.text("daily.result.submissionFailed")
        case .dailyClosed: AppLocalization.text("daily.result.closed")
        }
    }
}

private enum SinglePlayerFeedbackKind {
    case neutral
    case correct
    case incorrect
}
