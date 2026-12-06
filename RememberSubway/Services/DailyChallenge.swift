import Foundation

/// 오늘의 10역 문제 한 칸의 결과. 저장할 때는 한 글자(`rawValue`), 공유할 때는 이모지를 쓴다.
enum DailyChallengeMark: Character, Sendable {
    case correct = "G"
    case hinted = "Y"
    case wrong = "R"

    var emoji: String {
        switch self {
        case .correct: "🟩"
        case .hinted: "🟨"
        case .wrong: "🟥"
        }
    }

    static func marks(from results: String) -> [DailyChallengeMark] {
        results.compactMap(DailyChallengeMark.init(rawValue:))
    }

    static func results(from marks: [DailyChallengeMark]) -> String {
        String(marks.map(\.rawValue))
    }
}

/// 오늘의 10역: 지역마다 하루(한국 시간 0시 기준) 모두가 같은 10문제를 한 번만 푼다.
enum DailyChallenge {
    /// 1회차(#1) 날짜. 회차 번호는 이 날부터 지난 날 수 + 1이다.
    static let epochDateKey = "2026-12-07"
    static let questionCount = 10
    /// 1~3번 문제는 가능한 한 환승역을 정답으로 고른다.
    static let transferQuestionCount = 3
    static let appStoreURL = URL(string: "https://apps.apple.com/app/id6819558739")!

    /// 기기 시간대와 관계없이 하루 경계는 한국 시간(Asia/Seoul) 0시다.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    // MARK: 날짜

    /// 한국 시간 기준 "yyyy-MM-dd".
    static func dateKey(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 날짜 키가 가리키는 날의 한국 시간 0시.
    static func startDate(for dateKey: String) -> Date? {
        let parts = dateKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func dateKey(_ dateKey: String, addingDays days: Int) -> String? {
        guard let start = startDate(for: dateKey),
              let shifted = calendar.date(byAdding: .day, value: days, to: start) else { return nil }
        return self.dateKey(for: shifted)
    }

    /// 다음 문제가 열리는 시각(다음 한국 시간 0시).
    static func nextResetDate(after date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(86_400)
    }

    /// `epochDateKey`가 1회차. 그보다 이른 날은 0 이하가 된다.
    static func roundNumber(for dateKey: String) -> Int {
        guard let epoch = startDate(for: epochDateKey), let day = startDate(for: dateKey) else { return 0 }
        return (calendar.dateComponents([.day], from: epoch, to: day).day ?? 0) + 1
    }

    static func countdownText(until target: Date, from now: Date) -> String {
        let seconds = max(0, Int(target.timeIntervalSince(now).rounded(.down)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    // MARK: 연속 기록

    /// 오늘(또는 오늘을 아직 안 했으면 어제)까지 이어진 연속 참여 일수.
    static func currentStreak(playedDateKeys: Set<String>, todayKey: String) -> Int {
        var day = todayKey
        if !playedDateKeys.contains(day) {
            guard let yesterday = dateKey(todayKey, addingDays: -1), playedDateKeys.contains(yesterday) else { return 0 }
            day = yesterday
        }
        var streak = 0
        while playedDateKeys.contains(day) {
            streak += 1
            guard let previous = dateKey(day, addingDays: -1) else { break }
            day = previous
        }
        return streak
    }

    static func longestStreak(playedDateKeys: Set<String>) -> Int {
        var longest = 0
        for key in playedDateKeys {
            // 연속 구간의 첫날에서만 센다.
            if let previous = dateKey(key, addingDays: -1), playedDateKeys.contains(previous) { continue }
            var length = 0
            var day: String? = key
            while let current = day, playedDateKeys.contains(current) {
                length += 1
                day = dateKey(current, addingDays: 1)
            }
            longest = max(longest, length)
        }
        return longest
    }

    // MARK: 표시·공유

    /// "오늘의 10역 #N · 지역". 1회차 이전 날짜는 회차 번호를 빼고 표시한다.
    static func title(dateKey: String, regionName: String) -> String {
        let round = roundNumber(for: dateKey)
        return round >= 1
            ? AppLocalization.format("daily.titleRound.format", round, regionName)
            : AppLocalization.format("daily.titleNoRound.format", regionName)
    }

    /// 정답 없이 결과만 담은 공유 문구. 공유 문구는 앱 이름과 함께 한국어로 고정한다.
    static func shareText(dateKey: String, regionName: String, marks: [DailyChallengeMark], score: Int, streak: Int) -> String {
        let round = roundNumber(for: dateKey)
        let heading = round >= 1 ? "사이역 오늘의 10역 #\(round) · \(regionName)" : "사이역 오늘의 10역 · \(regionName)"
        var summary = "\(score)점"
        if streak > 0 { summary += " · 🔥\(streak)일" }
        return [heading, marks.map(\.emoji).joined(), summary, appStoreURL.absoluteString].joined(separator: "\n")
    }

    // MARK: 문제 선택

    /// (날짜 키, 지역, 문제 풀 버전)이 같으면 어느 기기에서든 같은 10문제를 같은 순서로 만든다.
    /// 표준 라이브러리 `shuffle`·`Hasher`는 OS 버전이나 실행마다 결과가 달라질 수 있어 쓰지 않는다.
    static func questions(catalog: TransitCatalog, regionID: String, dateKey: String) -> [SinglePlayerQuestion] {
        let stations = catalog.stationByID
        let regionLineIDs = Set(catalog.lines.lazy.filter { $0.regionID == regionID }.map(\.id))
        let patterns = catalog.routePatterns.filter { regionLineIDs.contains($0.lineID) }
        var slots = RouteQuestionSlot.uniqueSlots(in: patterns, minimumStationCount: 2)

        // 역 ID는 노선마다 따로라서, 환승역은 같은 지역 안에서 2개 이상 노선에 나오는 역 이름으로 판단한다.
        var linesByName: [String: Set<String>] = [:]
        for pattern in patterns {
            for id in pattern.stationIDs {
                if let name = stations[id]?.name { linesByName[name, default: []].insert(pattern.lineID) }
            }
        }

        var generator = SeededGenerator(seed: stableHash("daily:\(catalog.challengePoolVersion):\(regionID):\(dateKey)"))
        for index in stride(from: slots.count - 1, to: 0, by: -1) {
            let other = Int(generator.next() % UInt64(index + 1))
            slots.swapAt(index, other)
        }

        var usedNames = Set<String>()
        var picked: [RouteQuestionSlot] = []
        func pick(where isEligible: (String) -> Bool, until count: Int) {
            for slot in slots where picked.count < count {
                guard let name = stations[slot.targetStationID]?.name, isEligible(name),
                      usedNames.insert(name).inserted else { continue }
                picked.append(slot)
            }
        }
        pick(where: { (linesByName[$0]?.count ?? 0) >= 2 }, until: transferQuestionCount)
        pick(where: { _ in true }, until: questionCount)

        return picked.compactMap { slot in
            guard let target = stations[slot.targetStationID] else { return nil }
            return SinglePlayerQuestion(
                lineID: slot.pattern.lineID,
                routePatternID: slot.pattern.id,
                previous: slot.previousStationID.flatMap { stations[$0] },
                target: target,
                next: slot.nextStationID.flatMap { stations[$0] }
            )
        }
    }

    /// 64비트 FNV-1a. 기기·실행과 관계없이 같은 값을 낸다.
    static func stableHash(_ text: String) -> UInt64 {
        text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}
