import SwiftData
import SwiftUI

struct RootTabView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var catalogStore: TransitCatalogStore
    @EnvironmentObject private var gameCenter: GameCenterService
    @Query private var settings: [AppSettingsRecord]
    @Query private var pendingAchievements: [PendingAchievementRecord]
    @Query private var singlePlayerRecords: [SinglePlayerBestRecord]
    @Query(filter: #Predicate<DailyChallengeRecord> { $0.pendingSubmission }) private var pendingDailyRecords: [DailyChallengeRecord]
    @State private var showSettings = false
    @State private var showStats = false
    @State private var showStorageNotice: Bool
    @State private var selectedTab = RootTab.singlePlayer
    /// 각 탭 홈이 올려 보낸 현재 강조색. 탭 바 tint가 선택된 탭의 강조색을 따라간다.
    @State private var tabAccents: [RootTab: SubwayAccent] = [:]
    /// 영구 저장소를 열지 못해 인메모리 저장소로 실행 중인지 여부.
    let isStorageVolatile: Bool

    init(isStorageVolatile: Bool = false) {
        self.isStorageVolatile = isStorageVolatile
        _showStorageNotice = State(initialValue: isStorageVolatile)
    }

    var body: some View {
        Group {
            if catalogStore.isLoading {
                ProgressView()
                    .tint(SubwayTheme.allLines)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SubwayTheme.background.ignoresSafeArea())
            } else if let error = catalogStore.loadingError {
                EmptyStateView(title: AppLocalization.text("catalog.error.open.title"), message: error, symbol: "exclamationmark.triangle")
            } else {
                TabView(selection: $selectedTab) {
                    Tab(AppLocalization.text("tab.singlePlayer"), systemImage: "person.fill", value: RootTab.singlePlayer) {
                        NavigationStack {
                            SinglePlayerChallengeHomeView(
                                showSettings: $showSettings,
                                showStats: $showStats,
                            )
                        }
                        .onPreferenceChange(SubwayTabAccentPreferenceKey.self) { accent in
                            if let accent { tabAccents[.singlePlayer] = accent }
                        }
                    }
                    Tab(AppLocalization.text("tab.multiplayer"), systemImage: "person.3.fill", value: RootTab.multiplayer) {
                        MultiplayerContainerView(
                            catalog: catalogStore.catalog,
                            showSettings: $showSettings,
                            showStats: $showStats,
                        )
                        .onPreferenceChange(SubwayTabAccentPreferenceKey.self) { accent in
                            if let accent { tabAccents[.multiplayer] = accent }
                        }
                    }
                }
                .tint((tabAccents[selectedTab] ?? .allLines).emphasis)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showStorageNotice {
                StorageNoticeBanner { showStorageNotice = false }
            }
        }
        .task {
            prepareSettings()
            if gameCenter.isAuthenticated { await syncGameCenterQueue() }
        }
        .onChange(of: gameCenter.isAuthenticated) { _, authenticated in
            if authenticated { Task { await syncGameCenterQueue() } }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showStats) { NavigationStack { StatsView() } }
    }

    private func prepareSettings() {
        let record: AppSettingsRecord
        if let existing = settings.first {
            record = existing
        } else {
            record = AppSettingsRecord()
            modelContext.insert(record)
        }
        try? ProgressStore.removeLegacyProgressIfNeeded(settings: record, context: modelContext)
        // 이전 실행에서 오늘의 10역 도중 앱이 종료됐다면 남은 문제를 오답으로 채워 마감한다.
        try? ProgressStore.finalizeAbandonedDailyChallenges(context: modelContext)
    }

    private func syncGameCenterQueue() async {
        for record in pendingAchievements {
            if await gameCenter.reportAchievement(id: record.achievementID, percent: record.percentComplete) {
                modelContext.delete(record)
            }
        }
        for record in singlePlayerRecords where record.pendingSubmission {
            if await gameCenter.submitSinglePlayer(score: record.bestScore, leaderboardID: record.leaderboardID) {
                record.pendingSubmission = false
            }
        }
        // 일일 리더보드는 그날이 지나면 닫히므로 오늘 기록만 다시 보내고, 지난 날 대기분은 버린다.
        let todayKey = DailyChallenge.dateKey(for: .now)
        for record in pendingDailyRecords {
            if record.dateKey != todayKey {
                record.pendingSubmission = false
            } else if await gameCenter.submitSinglePlayer(
                score: record.score,
                leaderboardID: GameCenterService.dailyLeaderboardID(regionID: record.regionID)
            ) {
                record.pendingSubmission = false
            }
        }
        try? modelContext.save()
    }
}

private enum RootTab: Hashable {
    case singlePlayer
    case multiplayer
}

/// 기록이 저장되지 않는 상태를 알리는 비차단 안내. 닫으면 이번 실행 동안 다시 표시하지 않는다.
private struct StorageNoticeBanner: View {
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SubwayTheme.danger)
                .accessibilityHidden(true)
            Text(AppLocalization.text("storage.volatile.notice"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SubwayTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(AppLocalization.text("common.close"), systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .foregroundStyle(SubwayTheme.muted)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .background(SubwayTheme.stationSurface, in: RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SubwayTheme.controlCornerRadius, style: .continuous)
                .stroke(SubwayTheme.danger, lineWidth: 1)
        }
        .padding(.horizontal, AppLayout.pageHorizontal)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }
}

struct SettingsButton: ToolbarContent {
    @Binding var isPresented: Bool
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(AppLocalization.text("common.settings"), systemImage: "gearshape") { isPresented = true }
        }
    }
}

struct AppToolbar: ToolbarContent {
    @Binding var showStats: Bool
    @Binding var showSettings: Bool

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(AppLocalization.text("common.records"), systemImage: "chart.bar.fill") { showStats = true }
            Button(AppLocalization.text("common.settings"), systemImage: "gearshape") { showSettings = true }
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var catalogStore: TransitCatalogStore
    @EnvironmentObject private var gameCenter: GameCenterService
    @Query private var settings: [AppSettingsRecord]
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLocalization.text("settings.gameCenter.section")) {
                    LabeledContent(
                        AppLocalization.text("common.status"),
                        value: gameCenter.isAuthenticated
                            ? AppLocalization.text("gameCenter.signedIn")
                            : AppLocalization.text("gameCenter.signedOut")
                    )
                    Button(gameCenter.isAuthenticated
                        ? AppLocalization.text("gameCenter.openDashboard")
                        : AppLocalization.text("gameCenter.signIn")) {
                        gameCenter.isAuthenticated ? gameCenter.showDashboard() : gameCenter.authenticate()
                    }
                }
                Section(AppLocalization.text("settings.game.section")) {
                    Toggle(AppLocalization.text("settings.haptics"), isOn: settingBinding(\.hapticsEnabled))
                    Toggle(AppLocalization.text("settings.soundEffects"), isOn: settingBinding(\.soundEffectsEnabled))
                    TextField(AppLocalization.text("settings.multiplayerNickname"), text: nicknameBinding)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section(AppLocalization.text("settings.transitData.section")) {
                    LabeledContent(AppLocalization.text("settings.contentVersion"), value: catalogStore.catalog.contentVersion)
                    LabeledContent(AppLocalization.text("settings.dataAsOf"), value: catalogStore.catalog.dataAsOf)
                    ForEach(catalogStore.catalog.sources, id: \.self) { source in
                        Link(source.title, destination: source.url)
                    }
                }
                Section(AppLocalization.text("settings.appInfo.section")) {
                    LabeledContent(
                        AppLocalization.text("settings.privacy"),
                        value: AppLocalization.text("settings.privacy.none")
                    )
                    Text(AppLocalization.text("settings.appSummary"))
                }
            }
            .scrollContentBackground(.hidden)
            .background(SubwayTheme.background.ignoresSafeArea())
            .navigationTitle(AppLocalization.text("common.settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(AppLocalization.text("common.done")) { dismiss() } }
            }
        }
    }

    /// 기본값이 켬인 설정 스위치.
    private func settingBinding(_ keyPath: ReferenceWritableKeyPath<AppSettingsRecord, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings.first?[keyPath: keyPath] ?? true },
            set: { value in
                let record = settings.first ?? AppSettingsRecord()
                if record.modelContext == nil { modelContext.insert(record) }
                record[keyPath: keyPath] = value
                try? modelContext.save()
            }
        )
    }

    private var nicknameBinding: Binding<String> {
        Binding(
            get: { settings.first?.multiplayerNickname ?? "" },
            set: { value in
                let record = settings.first ?? AppSettingsRecord()
                if record.modelContext == nil { modelContext.insert(record) }
                record.multiplayerNickname = String(value.prefix(10))
                try? modelContext.save()
            }
        )
    }
}
