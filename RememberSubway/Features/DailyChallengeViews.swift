import SwiftData
import SwiftUI

extension DailyChallengeMark {
    var color: Color {
        switch self {
        case .correct: Color(hex: "#2E9E4F")
        case .hinted: SubwayTheme.action
        case .wrong: SubwayTheme.danger
        }
    }

    var accessibilityName: String {
        switch self {
        case .correct: AppLocalization.text("daily.mark.correct")
        case .hinted: AppLocalization.text("daily.mark.hinted")
        case .wrong: AppLocalization.text("daily.mark.wrong")
        }
    }
}

/// 오늘의 10역 문제별 결과 칸. 아직 풀지 않은 문제는 빈 테두리 칸으로 둔다.
struct DailyMarksRow: View {
    let marks: [DailyChallengeMark]
    var total = DailyChallenge.questionCount
    var size: CGFloat = 14

    var body: some View {
        HStack(spacing: size * 0.25) {
            ForEach(0..<total, id: \.self) { index in
                let mark = index < marks.count ? marks[index] : nil
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(mark?.color ?? SubwayTheme.stationSurface)
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                            .stroke(mark == nil ? SubwayTheme.border : .clear, lineWidth: 1)
                    }
                    .frame(width: size, height: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalization.format(
            "daily.marks.accessibility.format",
            marks.count,
            total,
            marks.filter { $0 != .wrong }.count
        ))
    }
}

/// 싱글플레이 홈 맨 위의 오늘의 10역 카드. 선택한 지역의 오늘 기록이 있으면 결과·다음 문제까지 남은 시간을, 없으면 시작 버튼을 보여 준다.
struct DailyChallengeHomeCard: View {
    @EnvironmentObject private var gameCenter: GameCenterService
    @Query private var records: [DailyChallengeRecord]
    let catalog: TransitCatalog
    let region: Region

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let todayKey = DailyChallenge.dateKey(for: context.date)
            let record = records.first { $0.dateKey == todayKey && $0.regionID == region.id }
            let streak = DailyChallenge.currentStreak(
                playedDateKeys: ProgressStore.playedDailyDateKeys(records),
                todayKey: todayKey
            )
            SubwayPanel(accented: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(DailyChallenge.title(dateKey: todayKey, regionName: region.name), systemImage: "calendar")
                            .font(.headline)
                            .foregroundStyle(SubwayTheme.ink)
                        Spacer(minLength: 8)
                        if streak > 0 {
                            Text(AppLocalization.format("daily.streak.format", streak))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(SubwayTheme.ink)
                        }
                    }
                    if let record {
                        played(record: record, todayKey: todayKey, streak: streak, now: context.date)
                    } else {
                        Text(AppLocalization.text("daily.home.description"))
                            .font(.subheadline)
                            .foregroundStyle(SubwayTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        NavigationLink {
                            SinglePlayerChallengePlayView(catalog: catalog, region: region, dailyDateKey: todayKey)
                        } label: {
                            Label(AppLocalization.text("daily.start"), systemImage: "play.fill")
                        }
                        .buttonStyle(SubwayActionButtonStyle(prominent: true))
                    }
                }
                .padding(18)
            }
        }
    }

    @ViewBuilder
    private func played(record: DailyChallengeRecord, todayKey: String, streak: Int, now: Date) -> some View {
        HStack(alignment: .center) {
            Text(AppLocalization.format("score.points.format", record.score))
                .font(.title2.bold().monospacedDigit())
                .foregroundStyle(SubwayTheme.ink)
            Spacer(minLength: 8)
            DailyMarksRow(marks: record.marks, size: 16)
        }
        Text(AppLocalization.format(
            "daily.nextIn.format",
            DailyChallenge.countdownText(until: DailyChallenge.nextResetDate(after: now), from: now)
        ))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(SubwayTheme.muted)
        HStack(spacing: 12) {
            ShareLink(item: DailyChallenge.shareText(
                dateKey: todayKey,
                regionName: region.name,
                marks: record.marks,
                score: record.score,
                streak: streak
            )) {
                Label(AppLocalization.text("daily.share"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(SubwayActionButtonStyle(prominent: false))
            if gameCenter.isAuthenticated {
                Button(AppLocalization.text("daily.ranking"), systemImage: "list.number") {
                    gameCenter.showLeaderboard(id: GameCenterService.dailyLeaderboardID(regionID: region.id))
                }
                .buttonStyle(SubwayActionButtonStyle(prominent: false))
            }
        }
    }
}

/// 결과 화면의 문제 목록 한 줄: 결과 칸, 이전 – **정답** – 다음.
struct DailyChallengeResultRow: View {
    let number: Int
    let question: SinglePlayerQuestion
    let mark: DailyChallengeMark
    let lineColor: Color

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(mark.color)
                .frame(width: 18, height: 18)
            Text("\(number)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(SubwayTheme.muted)
                .frame(minWidth: 20, alignment: .trailing)
            Circle().fill(lineColor).frame(width: 8, height: 8)
            Text(stationsText)
                .font(.subheadline)
                .foregroundStyle(SubwayTheme.muted)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalization.format(
            "daily.resultRow.accessibility.format",
            number,
            question.target.name,
            mark.accessibilityName
        ))
    }
}

extension DailyChallengeResultRow {
    /// 이전 – 정답(굵게) – 다음. 없는 인접 역은 '이전 역 없음'·'다음 역 없음'으로 쓴다.
    private var stationsText: AttributedString {
        var target = AttributedString(question.target.name)
        target.font = .subheadline.bold()
        target.foregroundColor = SubwayTheme.ink
        return AttributedString("\(question.previous?.name ?? AppLocalization.text("station.previous.none"))  –  ")
            + target
            + AttributedString("  –  \(question.next?.name ?? AppLocalization.text("station.next.none"))")
    }
}

/// 기록 시트의 오늘의 10역 섹션: 최근 14일 참여 점, 최고·평균 점수, 연속 기록.
struct DailyChallengeStatsSection: View {
    @Query private var records: [DailyChallengeRecord]
    private static let recentDayCount = 14

    var body: some View {
        let completed = records.filter(\.isCompleted)
        if !completed.isEmpty {
            let played = ProgressStore.playedDailyDateKeys(completed)
            let todayKey = DailyChallenge.dateKey(for: .now)
            Section(AppLocalization.text("daily.title")) {
                recentDays(played: played, todayKey: todayKey)
                LabeledContent(
                    AppLocalization.text("stats.daily.playedDays"),
                    value: AppLocalization.format("count.days.format", played.count)
                )
                LabeledContent(
                    AppLocalization.text("stats.bestScore"),
                    value: AppLocalization.format("score.points.format", completed.map(\.score).max() ?? 0)
                )
                LabeledContent(
                    AppLocalization.text("stats.daily.averageScore"),
                    value: AppLocalization.format(
                        "score.points.format",
                        Int((Double(completed.map(\.score).reduce(0, +)) / Double(completed.count)).rounded())
                    )
                )
                LabeledContent(
                    AppLocalization.text("stats.daily.currentStreak"),
                    value: AppLocalization.format("count.days.format", DailyChallenge.currentStreak(playedDateKeys: played, todayKey: todayKey))
                )
                LabeledContent(
                    AppLocalization.text("stats.daily.longestStreak"),
                    value: AppLocalization.format("count.days.format", DailyChallenge.longestStreak(playedDateKeys: played))
                )
            }
        }
    }

    private func recentDays(played: Set<String>, todayKey: String) -> some View {
        let keys = (0..<Self.recentDayCount).reversed().compactMap { DailyChallenge.dateKey(todayKey, addingDays: -$0) }
        return VStack(alignment: .leading, spacing: 6) {
            Text(AppLocalization.text("stats.daily.recentDays"))
                .font(.subheadline)
                .foregroundStyle(SubwayTheme.muted)
            HStack(spacing: 0) {
                ForEach(keys, id: \.self) { key in
                    VStack(spacing: 4) {
                        Circle()
                            .fill(played.contains(key) ? SubwayTheme.allLines : SubwayTheme.border.opacity(0.6))
                            .frame(width: 10, height: 10)
                        Text(String(key.suffix(2)).replacingOccurrences(of: "^0", with: "", options: .regularExpression))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(key == todayKey ? SubwayTheme.ink : SubwayTheme.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalization.format(
            "stats.daily.recentDays.accessibility.format",
            Self.recentDayCount,
            keys.filter(played.contains).count
        ))
    }
}
