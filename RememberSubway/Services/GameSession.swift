import Foundation

struct SinglePlayerQuestion: Hashable, Sendable {
    let lineID: String
    let routePatternID: String
    let previous: Station?
    let target: Station
    let next: Station?
}

/// 계통 안의 한 문제 자리(이전·정답·다음 역). 싱글·멀티 문제 생성이 같은 중복 제거 규칙을 쓴다.
struct RouteQuestionSlot {
    let pattern: RoutePattern
    let index: Int
    let previousStationID: String?
    let targetStationID: String
    let nextStationID: String?

    /// 계통 순서대로 훑으며 (이전 역 ID, 정답 역 ID, 다음 역 ID) 조합이 처음 나온 자리만 남긴다.
    /// 순환 계통은 첫 역과 마지막 역을 잇는다. 순환이 아닌 계통이 출발역으로 되돌아오는 고리로 시작하면
    /// (예: 6호선 응암순환), 첫 역의 이전 역은 고리를 돌아 다시 들어오기 직전 역이다.
    static func uniqueSlots(in patterns: [RoutePattern], minimumStationCount: Int) -> [RouteQuestionSlot] {
        var seenTriples = Set<String>()
        var slots: [RouteQuestionSlot] = []
        for pattern in patterns where pattern.stationIDs.count >= minimumStationCount {
            let ids = pattern.stationIDs
            let firstPrevious: String?
            if pattern.kind == .loop {
                firstPrevious = ids.last
            } else if let first = ids.first, let returnIndex = ids.dropFirst(2).firstIndex(of: first) {
                firstPrevious = ids[returnIndex - 1]
            } else {
                firstPrevious = nil
            }
            for index in ids.indices {
                let previous = index > 0 ? ids[index - 1] : firstPrevious
                let target = ids[index]
                let next = index + 1 < ids.count ? ids[index + 1] : (pattern.kind == .loop ? ids.first : nil)
                let triple = "\(previous ?? "none")|\(target)|\(next ?? "none")"
                guard seenTriples.insert(triple).inserted else { continue }
                slots.append(RouteQuestionSlot(
                    pattern: pattern,
                    index: index,
                    previousStationID: previous,
                    targetStationID: target,
                    nextStationID: next
                ))
            }
        }
        return slots
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}

enum SinglePlayerQuestionFactory {
    static func pointsPerCorrectAnswer(catalog: TransitCatalog, lineID: String?) -> Int {
        // 싱글플레이는 노선 길이와 관계없이 모든 문제를 100점 기준으로 계산한다.
        return 100
    }

    static func questions(
        catalog: TransitCatalog,
        regionID: String,
        lineID: String? = nil,
        shuffleSeed: UInt64? = nil
    ) -> [SinglePlayerQuestion] {
        let stations = catalog.stationByID
        let regionLineIDs = Set(catalog.lines.lazy.filter { $0.regionID == regionID }.map(\.id))
        let patterns = catalog.routePatterns.filter {
            regionLineIDs.contains($0.lineID) && (lineID == nil || $0.lineID == lineID)
        }
        // 계통이 겹치는 구간(예: 경춘선 상봉~춘천)은 같은 (이전, 정답, 다음) 조합을 한 번만 출제한다.
        var questions = RouteQuestionSlot.uniqueSlots(in: patterns, minimumStationCount: 2).compactMap { slot -> SinglePlayerQuestion? in
            guard let target = stations[slot.targetStationID] else { return nil }
            return SinglePlayerQuestion(
                lineID: slot.pattern.lineID,
                routePatternID: slot.pattern.id,
                previous: slot.previousStationID.flatMap { stations[$0] },
                target: target,
                next: slot.nextStationID.flatMap { stations[$0] }
            )
        }
        let seedText = "\(catalog.challengePoolVersion):\(regionID):\(lineID ?? "all")"
        let seed = seedText.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let attemptSeed = shuffleSeed ?? UInt64.random(in: UInt64.min...UInt64.max)
        var generator = SeededGenerator(seed: seed ^ attemptSeed)
        questions.shuffle(using: &generator)
        return questions
    }
}

/// 문제 제한 시간. 일시정지하면 남은 시간을 보존하고 재개 시 그 시간부터 다시 줄어든다.
struct QuestionCountdown: Equatable {
    let duration: TimeInterval
    private(set) var deadline: Date?
    private(set) var pausedRemaining: TimeInterval?

    init(duration: TimeInterval) {
        self.duration = duration
    }

    var isPaused: Bool { pausedRemaining != nil }

    func remaining(at now: Date) -> TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        guard let deadline else { return duration }
        return max(0, deadline.timeIntervalSince(now))
    }

    mutating func start(at now: Date) {
        deadline = now.addingTimeInterval(duration)
        pausedRemaining = nil
    }

    mutating func pause(at now: Date) {
        guard !isPaused, deadline != nil else { return }
        pausedRemaining = remaining(at: now)
        deadline = nil
    }

    mutating func resume(at now: Date) {
        guard let pausedRemaining else { return }
        deadline = now.addingTimeInterval(pausedRemaining)
        self.pausedRemaining = nil
    }
}

/// 싱글플레이 한 문제의 진행 단계와 그 단계의 시계. 15초는 `asking`에서만 흐르고,
/// 정답 공개와 표지판 전환은 각자의 시계를 써서 연출이 플레이어의 시간을 쓰지 않는다.
struct QuestionStage: Equatable {
    enum Phase: Equatable {
        /// 입력을 받는 중
        case asking
        /// 정답 도장이 찍힌 표지판을 잠깐 보여 주는 중
        case correctReveal
        /// 오답·시간 초과로 정답을 공개하는 중
        case incorrectReveal
        /// 다음 문제 표지판이 들어오는 중
        case sliding

        /// Reduce Motion에서는 미끄러지는 시간 없이, 그만큼 정답을 더 보여 주고 바로 바꾼다.
        func duration(reduceMotion: Bool = false) -> TimeInterval {
            switch self {
            case .asking: SinglePlayerSession.roundDuration
            case .correctReveal: reduceMotion ? 0.42 : 0.18
            case .incorrectReveal: 1.5
            case .sliding: reduceMotion ? 0 : 0.24
            }
        }
    }

    /// 키보드가 올라와 배치가 자리 잡는 시간. 이만큼 먼저 키보드를 올려 표지판이 움직이는 동안 배치가 흔들리지 않게 한다.
    static let keyboardLead: TimeInterval = 0.35

    private(set) var phase = Phase.asking
    private var clock = QuestionCountdown(duration: SinglePlayerSession.roundDuration)
    /// 정답 공개 중에 멈춰 보여 줄, 제출 순간의 남은 시간.
    private var submittedTime = SinglePlayerSession.roundDuration

    /// 답안 제출과 힌트를 받을 수 있는지.
    var acceptsAnswer: Bool { phase == .asking && !clock.isPaused }

    mutating func enter(_ phase: Phase, at now: Date, reduceMotion: Bool = false) {
        submittedTime = phase == .sliding ? SinglePlayerSession.roundDuration : timeRemaining(at: now)
        self.phase = phase
        clock = QuestionCountdown(duration: phase.duration(reduceMotion: reduceMotion))
        clock.start(at: now)
    }

    /// 화면에 보여 줄 문제의 남은 시간. 공개 중에는 제출 순간에, 전환 중에는 새 문제의 제한 시간에 멈춰 있다.
    func timeRemaining(at now: Date) -> TimeInterval {
        phase == .asking ? clock.remaining(at: now) : submittedTime
    }

    /// 현재 단계가 끝날 때까지 남은 시간.
    func phaseRemaining(at now: Date) -> TimeInterval { clock.remaining(at: now) }

    mutating func pause(at now: Date) { clock.pause(at: now) }

    /// 멈춘 단계를 이어 간다. 정답 공개 중이었다면 키보드가 다시 올라올 시간을 두고 이어 간다.
    mutating func resume(at now: Date) {
        let isRevealing = phase == .correctReveal || phase == .incorrectReveal
        clock.resume(at: isRevealing ? now.addingTimeInterval(Self.keyboardLead) : now)
    }
}

@MainActor
final class SinglePlayerSession: ObservableObject {
    enum SubmissionResult: Equatable { case correct, incorrect, ignored }

    nonisolated static let roundDuration: TimeInterval = 15
    nonisolated static let fullScoreRemainingTime: TimeInterval = 10

    @Published private(set) var lives = 3
    @Published private(set) var score = 0
    @Published private(set) var index = 0
    @Published private(set) var hintVisible = false
    @Published private(set) var isFinished = false
    @Published private(set) var isRevealingIncorrectAnswer = false
    /// 중단 확인 팝업이 떠 있는 동안 입력·힌트·시간 초과를 막는다.
    @Published private(set) var isPaused = false

    @Published private(set) var questions: [SinglePlayerQuestion]
    /// 문제별 결과. 정해진 문제 수만 푸는 모드(오늘의 10역)에서만 쌓는다.
    @Published private(set) var marks: [DailyChallengeMark] = []
    let pointsPerCorrectAnswer: Int
    /// 정해진 문제 수만 하트 없이 끝까지 푸는 모드(오늘의 10역). nil이면 하트 3개로 계속 출제한다.
    let questionLimit: Int?

    init(questions: [SinglePlayerQuestion], pointsPerCorrectAnswer: Int = 100, questionLimit: Int? = nil) {
        self.questions = questions
        self.pointsPerCorrectAnswer = pointsPerCorrectAnswer
        self.questionLimit = questionLimit.map { min($0, questions.count) }
    }

    /// 지금 공개한 오답이 마지막이라 공개가 끝나면 결과 화면으로 넘어가는지.
    var finishesAfterReveal: Bool {
        isRevealingIncorrectAnswer && (lives == 0 || hasPlayedAllLimitedQuestions)
    }

    private var hasPlayedAllLimitedQuestions: Bool {
        questionLimit.map { marks.count >= $0 } ?? false
    }

    var current: SinglePlayerQuestion? { questions.isEmpty ? nil : questions[index % questions.count] }
    var hint: String { current.map { AnswerMatcher.initialConsonants(of: $0.target.name) } ?? "" }

    func useHint() {
        guard !isFinished, !isRevealingIncorrectAnswer, !isPaused else { return }
        hintVisible = true
    }

    func pause() {
        guard !isFinished else { return }
        isPaused = true
    }

    func resume() {
        isPaused = false
    }

    func restart() {
        lives = 3
        score = 0
        index = 0
        marks = []
        hintVisible = false
        isFinished = false
        isRevealingIncorrectAnswer = false
        isPaused = false
        questions.shuffle()
    }

    @discardableResult
    func submit(
        _ answer: String,
        remainingTime: TimeInterval = SinglePlayerSession.roundDuration
    ) -> SubmissionResult {
        guard !isFinished, !isRevealingIncorrectAnswer, !isPaused, let current else { return .ignored }
        if AnswerMatcher.matches(answer, station: current.target) {
            score += Self.points(
                basePoints: pointsPerCorrectAnswer,
                hintUsed: hintVisible,
                remainingTime: remainingTime
            )
            if questionLimit != nil { marks.append(hintVisible ? .hinted : .correct) }
            if hasPlayedAllLimitedQuestions {
                hintVisible = false
                isFinished = true
            } else {
                advanceQuestion()
            }
            return .correct
        }
        return expireCurrentQuestion()
    }

    @discardableResult
    func expireCurrentQuestion() -> SubmissionResult {
        guard !isFinished, !isRevealingIncorrectAnswer, !isPaused, current != nil else { return .ignored }
        if questionLimit != nil {
            marks.append(.wrong)
        } else {
            lives -= 1
        }
        isRevealingIncorrectAnswer = true
        return .incorrect
    }

    /// 정해진 문제 수 모드에서 중간에 그만두면 남은 문제를 모두 오답으로 채우고 끝낸다.
    func finishRemainingAsWrong() {
        guard let questionLimit, !isFinished else { return }
        marks += Array(repeating: .wrong, count: max(0, questionLimit - marks.count))
        isRevealingIncorrectAnswer = false
        isPaused = false
        hintVisible = false
        isFinished = true
    }

    static func points(basePoints: Int, hintUsed: Bool, remainingTime: TimeInterval) -> Int {
        let hintAdjustedPoints = hintUsed ? basePoints / 2 : basePoints
        let clampedTime = min(max(remainingTime, 0), fullScoreRemainingTime)
        let multiplier = clampedTime / fullScoreRemainingTime
        return Int((Double(hintAdjustedPoints) * multiplier).rounded(.down))
    }

    func continueAfterIncorrectAnswer() {
        guard isRevealingIncorrectAnswer else { return }
        let finishes = finishesAfterReveal
        isRevealingIncorrectAnswer = false
        if finishes {
            isFinished = true
        } else {
            advanceQuestion()
        }
    }

    private func advanceQuestion() {
        index += 1
        hintVisible = false
        if index >= questions.count {
            questions.shuffle()
            index = 0
        }
    }
}
