import Foundation
import SwiftData

@Model
final class SegmentProgressRecord {
    @Attribute(.unique) var segmentID: String
    var routePatternID: String
    var bestStars: Int
    var attempts: Int
    var completions: Int
    var wrongAnswers: Int
    var updatedAt: Date

    init(segmentID: String, routePatternID: String, bestStars: Int = 0, attempts: Int = 0, completions: Int = 0, wrongAnswers: Int = 0, updatedAt: Date = .now) {
        self.segmentID = segmentID
        self.routePatternID = routePatternID
        self.bestStars = bestStars
        self.attempts = attempts
        self.completions = completions
        self.wrongAnswers = wrongAnswers
        self.updatedAt = updatedAt
    }
}

@Model
final class SinglePlayerBestRecord {
    @Attribute(.unique) var key: String
    var poolVersion: String
    var scopeID: String = "legacy"
    var leaderboardID: String = "com.evolvingark.remembersubway.single.v1"
    var bestScore: Int
    var pendingSubmission: Bool
    var updatedAt: Date

    init(
        poolVersion: String,
        scopeID: String = "legacy",
        leaderboardID: String = "com.evolvingark.remembersubway.single.v1",
        bestScore: Int = 0,
        pendingSubmission: Bool = false,
        updatedAt: Date = .now
    ) {
        self.key = "\(poolVersion):\(scopeID)"
        self.poolVersion = poolVersion
        self.scopeID = scopeID
        self.leaderboardID = leaderboardID
        self.bestScore = bestScore
        self.pendingSubmission = pendingSubmission
        self.updatedAt = updatedAt
    }
}

@Model
final class AppSettingsRecord {
    @Attribute(.unique) var key: String
    var hasCompletedTutorial: Bool
    var hapticsEnabled: Bool
    var multiplayerNickname: String = ""
    var didRemoveLegacyProgress: Bool = false
    /// 1.4.0에서 추가. 기존 저장소는 기본값(켬)으로 채워진다.
    var soundEffectsEnabled: Bool = true

    init(
        key: String = "settings",
        hasCompletedTutorial: Bool = false,
        hapticsEnabled: Bool = true,
        multiplayerNickname: String = "",
        didRemoveLegacyProgress: Bool = false,
        soundEffectsEnabled: Bool = true
    ) {
        self.key = key
        self.hasCompletedTutorial = hasCompletedTutorial
        self.hapticsEnabled = hapticsEnabled
        self.multiplayerNickname = multiplayerNickname
        self.didRemoveLegacyProgress = didRemoveLegacyProgress
        self.soundEffectsEnabled = soundEffectsEnabled
    }
}

@Model
final class MultiplayerProfileRecord {
    @Attribute(.unique) var key: String
    var matches: Int
    var wins: Int
    var podiums: Int
    var correctAnswers: Int
    var totalQuestions: Int
    var bestScore: Int
    var updatedAt: Date

    init(
        key: String = "multiplayer-profile",
        matches: Int = 0,
        wins: Int = 0,
        podiums: Int = 0,
        correctAnswers: Int = 0,
        totalQuestions: Int = 0,
        bestScore: Int = 0,
        updatedAt: Date = .now
    ) {
        self.key = key
        self.matches = matches
        self.wins = wins
        self.podiums = podiums
        self.correctAnswers = correctAnswers
        self.totalQuestions = totalQuestions
        self.bestScore = bestScore
        self.updatedAt = updatedAt
    }
}

@Model
final class MultiplayerMatchRecord {
    @Attribute(.unique) var id: UUID
    var playedAt: Date
    var regionID: String
    var lineID: String
    var score: Int
    var rank: Int
    var playerCount: Int
    var correctAnswers: Int
    var hintsUsed: Int
    var wrongAnswers: Int

    init(
        id: UUID = UUID(),
        playedAt: Date = .now,
        regionID: String,
        lineID: String,
        score: Int,
        rank: Int,
        playerCount: Int,
        correctAnswers: Int,
        hintsUsed: Int,
        wrongAnswers: Int
    ) {
        self.id = id
        self.playedAt = playedAt
        self.regionID = regionID
        self.lineID = lineID
        self.score = score
        self.rank = rank
        self.playerCount = playerCount
        self.correctAnswers = correctAnswers
        self.hintsUsed = hintsUsed
        self.wrongAnswers = wrongAnswers
    }
}

@Model
final class PendingAchievementRecord {
    @Attribute(.unique) var achievementID: String
    var percentComplete: Double
    var updatedAt: Date

    init(achievementID: String, percentComplete: Double = 100, updatedAt: Date = .now) {
        self.achievementID = achievementID
        self.percentComplete = percentComplete
        self.updatedAt = updatedAt
    }
}

/// 오늘의 10역 지역별 하루 기록. 시작하는 순간 만들어 하루 한 번만 도전하게 하고,
/// 문제를 풀 때마다 진행을 저장해 중간에 앱이 종료돼도 다음 실행 때 남은 문제를 오답으로 마무리한다.
@Model
final class DailyChallengeRecord {
    /// "dateKey:regionID"
    @Attribute(.unique) var key: String
    /// 한국 시간 기준 "yyyy-MM-dd"
    var dateKey: String
    var regionID: String
    var poolVersion: String
    var score: Int
    /// 문제별 결과 글자(`DailyChallengeMark.rawValue`)를 이어 붙인 문자열.
    var results: String
    var startedAt: Date
    var completedAt: Date?
    var pendingSubmission: Bool

    init(
        dateKey: String,
        regionID: String,
        poolVersion: String,
        score: Int = 0,
        results: String = "",
        startedAt: Date = .now,
        completedAt: Date? = nil,
        pendingSubmission: Bool = false
    ) {
        self.key = Self.key(dateKey: dateKey, regionID: regionID)
        self.dateKey = dateKey
        self.regionID = regionID
        self.poolVersion = poolVersion
        self.score = score
        self.results = results
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.pendingSubmission = pendingSubmission
    }

    static func key(dateKey: String, regionID: String) -> String { "\(dateKey):\(regionID)" }

    var marks: [DailyChallengeMark] { DailyChallengeMark.marks(from: results) }
    var isCompleted: Bool { completedAt != nil }
}
