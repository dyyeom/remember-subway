import Foundation
import SwiftData
import Testing
@testable import RememberSubway

@MainActor
struct DailyChallengeTests {
    private static func utc(_ text: String) -> Date {
        try! Date(text, strategy: .iso8601)
    }

    // MARK: 날짜·회차

    @Test func dateKeyUsesSeoulMidnightRegardlessOfDeviceTimeZone() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for identifier in ["Asia/Seoul", "America/Los_Angeles", "UTC"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            #expect(DailyChallenge.dateKey(for: Self.utc("2026-12-15T14:59:59Z")) == "2026-12-15")
            #expect(DailyChallenge.dateKey(for: Self.utc("2026-12-15T15:00:00Z")) == "2026-12-16")
            #expect(DailyChallenge.nextResetDate(after: Self.utc("2026-12-15T14:59:59Z")) == Self.utc("2026-12-15T15:00:00Z"))
            #expect(DailyChallenge.nextResetDate(after: Self.utc("2026-12-15T15:00:00Z")) == Self.utc("2026-12-16T15:00:00Z"))
        }
    }

    @Test func roundNumberCountsFromEpoch() {
        #expect(DailyChallenge.epochDateKey == "2026-12-07")
        #expect(DailyChallenge.roundNumber(for: "2026-12-07") == 1)
        #expect(DailyChallenge.roundNumber(for: "2026-12-08") == 2)
        #expect(DailyChallenge.roundNumber(for: "2027-01-17") == 42)
        #expect(DailyChallenge.roundNumber(for: "2026-12-06") == 0)
    }

    @Test func countdownFormatsHoursMinutesSeconds() {
        let now = Self.utc("2026-12-15T10:00:00Z")
        #expect(DailyChallenge.countdownText(until: DailyChallenge.nextResetDate(after: now), from: now) == "05:00:00")
        #expect(DailyChallenge.countdownText(until: now.addingTimeInterval(3_725.9), from: now) == "01:02:05")
    }

    // MARK: 문제 선택

    @Test func stableHashIsFNV1a() {
        // 표준 FNV-1a 64비트 값. 알고리즘이 바뀌면 기기 사이에 문제가 달라지므로 고정한다.
        #expect(DailyChallenge.stableHash("") == 0xCBF2_9CE4_8422_2325)
        #expect(DailyChallenge.stableHash("a") == 0xAF63_DC4C_8601_EC8C)
    }

    @Test func questionsAreDeterministicPerDateAndRegion() throws {
        let catalog = try TransitCatalogStore.load(from: .main)
        for region in catalog.regions {
            let first = DailyChallenge.questions(catalog: catalog, regionID: region.id, dateKey: "2026-12-15")
            let repeated = DailyChallenge.questions(catalog: catalog, regionID: region.id, dateKey: "2026-12-15")
            let nextDay = DailyChallenge.questions(catalog: catalog, regionID: region.id, dateKey: "2026-12-16")
            #expect(first.count == DailyChallenge.questionCount)
            #expect(first == repeated)
            #expect(first != nextDay)
        }
        let capital = DailyChallenge.questions(catalog: catalog, regionID: "capital", dateKey: "2026-12-15")
        let busan = DailyChallenge.questions(catalog: catalog, regionID: "busan", dateKey: "2026-12-15")
        #expect(capital != busan)
    }

    @Test func questionsHaveNoDuplicateTargetStationsAndStayInRegion() throws {
        let catalog = try TransitCatalogStore.load(from: .main)
        for region in catalog.regions {
            for day in 15...31 {
                let questions = DailyChallenge.questions(catalog: catalog, regionID: region.id, dateKey: "2026-12-\(day)")
                #expect(Set(questions.map(\.target.name)).count == questions.count)
                #expect(questions.allSatisfy { catalog.lineByID[$0.lineID]?.regionID == region.id })
            }
        }
    }

    @Test func firstThreeQuestionsAreTransferStationsWhenAvailable() throws {
        let catalog = try TransitCatalogStore.load(from: .main)
        for region in catalog.regions {
            let regionLineIDs = Set(catalog.lines(in: region).map(\.id))
            var linesByName: [String: Set<String>] = [:]
            for pattern in catalog.routePatterns where regionLineIDs.contains(pattern.lineID) {
                for id in pattern.stationIDs {
                    if let name = catalog.stationByID[id]?.name { linesByName[name, default: []].insert(pattern.lineID) }
                }
            }
            let transferCount = linesByName.values.filter { $0.count >= 2 }.count
            for day in 15...21 {
                let questions = DailyChallenge.questions(catalog: catalog, regionID: region.id, dateKey: "2026-12-\(day)")
                #expect(questions.count == DailyChallenge.questionCount)
                let expectedTransfers = min(transferCount, DailyChallenge.transferQuestionCount)
                for question in questions.prefix(expectedTransfers) {
                    #expect((linesByName[question.target.name]?.count ?? 0) >= 2, "\(region.id) \(question.target.name)")
                }
            }
        }
    }

    // MARK: 연속 기록

    @Test func currentStreakCountsThroughTodayOrYesterday() {
        let played: Set<String> = ["2026-12-13", "2026-12-14", "2026-12-15"]
        #expect(DailyChallenge.currentStreak(playedDateKeys: played, todayKey: "2026-12-15") == 3)
        // 오늘 아직 안 했어도 어제까지 이어진 기록을 보여 준다.
        #expect(DailyChallenge.currentStreak(playedDateKeys: played, todayKey: "2026-12-16") == 3)
        // 하루를 건너뛰면 끊긴다.
        #expect(DailyChallenge.currentStreak(playedDateKeys: played, todayKey: "2026-12-17") == 0)
        #expect(DailyChallenge.currentStreak(playedDateKeys: ["2026-12-10", "2026-12-12"], todayKey: "2026-12-12") == 1)
        #expect(DailyChallenge.currentStreak(playedDateKeys: [], todayKey: "2026-12-12") == 0)
        // 월·연 경계.
        #expect(DailyChallenge.currentStreak(playedDateKeys: ["2026-12-31", "2027-01-01"], todayKey: "2027-01-01") == 2)
    }

    @Test func longestStreakFindsLongestRun() {
        let played: Set<String> = ["2026-12-15", "2026-12-16", "2026-12-18", "2026-12-19", "2026-12-20", "2026-12-31", "2027-01-01"]
        #expect(DailyChallenge.longestStreak(playedDateKeys: played) == 3)
        #expect(DailyChallenge.longestStreak(playedDateKeys: []) == 0)
    }

    // MARK: 공유

    @Test func shareTextMatchesFormat() {
        let marks: [DailyChallengeMark] = [.correct, .correct, .hinted, .wrong, .correct, .correct, .correct, .hinted, .correct, .correct]
        let text = DailyChallenge.shareText(dateKey: "2027-01-17", regionName: "수도권", marks: marks, score: 870, streak: 5)
        #expect(text == """
        사이역 오늘의 10역 #42 · 수도권
        🟩🟩🟨🟥🟩🟩🟩🟨🟩🟩
        870점 · 🔥5일
        https://apps.apple.com/app/id6819558739
        """)
    }

    // MARK: 세션·저장

    private func makeQuestions(count: Int = 10) -> [SinglePlayerQuestion] {
        (0..<count).map { index in
            SinglePlayerQuestion(
                lineID: "line", routePatternID: "route",
                previous: Station(id: "p\(index)", name: "이전\(index)", fullName: nil, aliases: []),
                target: Station(id: "t\(index)", name: "정답\(index)", fullName: nil, aliases: []),
                next: Station(id: "n\(index)", name: "다음\(index)", fullName: nil, aliases: [])
            )
        }
    }

    @Test func dailySessionPlaysAllTenWithoutHearts() {
        let session = SinglePlayerSession(questions: makeQuestions(), questionLimit: DailyChallenge.questionCount)
        for index in 0..<9 {
            #expect(session.expireCurrentQuestion() == .incorrect)
            #expect(session.current?.target.name == "정답\(index)")
            session.continueAfterIncorrectAnswer()
            #expect(!session.isFinished)
        }
        #expect(session.lives == 3)
        #expect(session.submit("정답9") == .correct)
        #expect(session.isFinished)
        #expect(session.marks == Array(repeating: .wrong, count: 9) + [.correct])
        #expect(session.score == 100)
    }

    @Test func dailySessionMaxScoreIsOneThousandAndHintIsYellow() {
        let session = SinglePlayerSession(questions: makeQuestions(), questionLimit: DailyChallenge.questionCount)
        for index in 0..<10 {
            if index == 0 { session.useHint() }
            #expect(session.submit("정답\(index)") == .correct)
        }
        #expect(session.isFinished)
        #expect(session.score == 950)
        #expect(session.marks.first == .hinted)
        #expect(session.marks.dropFirst().allSatisfy { $0 == .correct })

        let perfect = SinglePlayerSession(questions: makeQuestions(), questionLimit: DailyChallenge.questionCount)
        for index in 0..<10 { perfect.submit("정답\(index)") }
        #expect(perfect.score == 1_000)
    }

    @Test func quittingMidwayMarksRemainingQuestionsWrong() {
        let session = SinglePlayerSession(questions: makeQuestions(), questionLimit: DailyChallenge.questionCount)
        session.submit("정답0")
        session.useHint()
        session.submit("정답1")
        session.submit("오답")
        session.pause()
        session.finishRemainingAsWrong()
        #expect(session.isFinished)
        #expect(!session.isRevealingIncorrectAnswer)
        #expect(DailyChallengeMark.results(from: session.marks) == "GYRRRRRRRR")
        #expect(session.score == 150)
    }

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: DailyChallengeRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func startingLocksTheDayForThatRegion() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try #require(try ProgressStore.startDailyChallenge(dateKey: "2026-12-15", regionID: "capital", poolVersion: "p", context: context))
        #expect(record.key == "2026-12-15:capital")
        #expect(try ProgressStore.startDailyChallenge(dateKey: "2026-12-15", regionID: "capital", poolVersion: "p", context: context) == nil)
        #expect(try ProgressStore.startDailyChallenge(dateKey: "2026-12-15", regionID: "busan", poolVersion: "p", context: context) != nil)
        #expect(try ProgressStore.startDailyChallenge(dateKey: "2026-12-16", regionID: "capital", poolVersion: "p", context: context) != nil)
    }

    @Test func abandonedRecordIsFinalizedWithRemainingWrong() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try #require(try ProgressStore.startDailyChallenge(dateKey: "2026-12-15", regionID: "capital", poolVersion: "p", context: context))
        try ProgressStore.saveDailyProgress(record, score: 150, marks: [.correct, .hinted], completed: false, context: context)
        #expect(!record.isCompleted)
        #expect(ProgressStore.playedDailyDateKeys([record]).isEmpty)

        try ProgressStore.finalizeAbandonedDailyChallenges(context: context)
        #expect(record.isCompleted)
        #expect(record.results == "GYRRRRRRRR")
        #expect(record.score == 150)
        #expect(record.pendingSubmission)
        #expect(ProgressStore.playedDailyDateKeys([record]) == ["2026-12-15"])

        // 마감된 기록은 더 바뀌지 않는다.
        try ProgressStore.saveDailyProgress(record, score: 900, marks: [], completed: true, context: context)
        #expect(record.score == 150)
    }

    @Test func zeroScoreDailyIsNotQueuedForGameCenter() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let record = try #require(try ProgressStore.startDailyChallenge(dateKey: "2026-12-15", regionID: "daejeon", poolVersion: "p", context: context))
        try ProgressStore.saveDailyProgress(record, score: 0, marks: Array(repeating: .wrong, count: 10), completed: true, context: context)
        #expect(record.isCompleted)
        #expect(!record.pendingSubmission)
    }

    @Test func existingStoreOpensWithDailyChallengeModelAdded() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "daily-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "default.store")

        // 1.2.x 스키마(오늘의 10역 모델 없음)로 저장소를 만든다.
        do {
            let oldSchema = Schema([
                SegmentProgressRecord.self, SinglePlayerBestRecord.self, AppSettingsRecord.self,
                PendingAchievementRecord.self, MultiplayerProfileRecord.self, MultiplayerMatchRecord.self
            ])
            let container = try ModelContainer(for: oldSchema, configurations: ModelConfiguration(schema: oldSchema, url: url))
            container.mainContext.insert(SinglePlayerBestRecord(poolVersion: "v1", scopeID: "region:capital", bestScore: 700))
            try container.mainContext.save()
        }

        let storage = AppModelContainer.make(configuration: ModelConfiguration(schema: AppModelContainer.schema, url: url))
        #expect(storage.isPersistent)
        let context = storage.container.mainContext
        #expect(try context.fetch(FetchDescriptor<SinglePlayerBestRecord>()).first?.bestScore == 700)
        _ = try ProgressStore.startDailyChallenge(dateKey: "2026-12-15", regionID: "capital", poolVersion: "p", context: context)
        #expect(try context.fetch(FetchDescriptor<DailyChallengeRecord>()).count == 1)
    }

    @Test func dailyLeaderboardIDsFollowScheme() {
        #expect(GameCenterService.dailyLeaderboardID(regionID: "capital") == "com.evolvingark.remembersubway.daily.capital.v1")
        #expect(GameCenterService.dailyLeaderboardID(regionID: "busan") == "com.evolvingark.remembersubway.daily.busan.v1")
    }
}
