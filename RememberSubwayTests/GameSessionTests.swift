import AVFoundation
import Foundation
import Testing
@testable import RememberSubway

@MainActor
struct GameSessionTests {
    private let stations = [
        Station(id: "a", name: "가역", fullName: nil, aliases: []),
        Station(id: "b", name: "나역", fullName: nil, aliases: []),
        Station(id: "c", name: "다역", fullName: nil, aliases: [])
    ]

    @Test func  singlePlayerSessionKeepsPlayingAcrossConsecutiveCorrectAnswers() {
        let questions = [
            SinglePlayerQuestion(lineID: "line", routePatternID: "route", previous: stations[0], target: stations[1], next: stations[2]),
            SinglePlayerQuestion(lineID: "line", routePatternID: "route", previous: stations[1], target: stations[2], next: stations[0])
        ]
        let session = SinglePlayerSession(questions: questions)

        #expect(session.submit("나역") == .correct)
        #expect(session.current?.target.name == "다역")
        #expect(!session.isFinished)
        #expect(session.submit("다역") == .correct)
        #expect(Set(session.questions.map(\.target.name)) == Set(["나역", "다역"]))
        #expect(!session.isFinished)
    }

    @Test func lineScoreUsesConfiguredPointsAndHintAwardsHalf() {
        let questions = [SinglePlayerQuestion(
            lineID: "line", routePatternID: "route",
            previous: stations[0], target: stations[1], next: stations[2]
        )]
        let session = SinglePlayerSession(questions: questions, pointsPerCorrectAnswer: 510)

        session.useHint()
        #expect(session.submit("나역") == .correct)
        #expect(session.score == 255)
    }

    @Test func  singlePlayerTimeScoreIsFullForFirstFiveSecondsThenDropsLinearly() {
        #expect(SinglePlayerSession.points(basePoints: 500, hintUsed: false, remainingTime: 15) == 500)
        #expect(SinglePlayerSession.points(basePoints: 500, hintUsed: false, remainingTime: 10) == 500)
        #expect(SinglePlayerSession.points(basePoints: 500, hintUsed: false, remainingTime: 9) == 450)
        #expect(SinglePlayerSession.points(basePoints: 500, hintUsed: false, remainingTime: 5) == 250)
        #expect(SinglePlayerSession.points(basePoints: 500, hintUsed: false, remainingTime: 0) == 0)
    }

    @Test func  singlePlayerTimeScoreAppliesHintReductionBeforeTimeReduction() {
        let question = SinglePlayerQuestion(
            lineID: "line", routePatternID: "route",
            previous: stations[0], target: stations[1], next: stations[2]
        )
        let session = SinglePlayerSession(questions: [question], pointsPerCorrectAnswer: 510)

        session.useHint()
        #expect(session.submit("나역", remainingTime: 8) == .correct)
        #expect(session.score == 204)
    }

    @Test func  singlePlayerTimeoutLosesLifeAndRevealsAnswer() {
        let question = SinglePlayerQuestion(
            lineID: "line", routePatternID: "route",
            previous: stations[0], target: stations[1], next: stations[2]
        )
        let session = SinglePlayerSession(questions: [question])

        #expect(session.expireCurrentQuestion() == .incorrect)
        #expect(session.lives == 2)
        #expect(session.isRevealingIncorrectAnswer)
        #expect(session.current?.target.name == "나역")
    }

    @Test func incorrectAnswerWaitsForRevealThenAdvances() {
        let questions = [
            SinglePlayerQuestion(lineID: "line", routePatternID: "route", previous: stations[0], target: stations[1], next: stations[2]),
            SinglePlayerQuestion(lineID: "line", routePatternID: "route", previous: stations[1], target: stations[2], next: stations[0])
        ]
        let session = SinglePlayerSession(questions: questions)

        #expect(session.submit("오답") == .incorrect)
        #expect(session.current?.target.name == "나역")
        #expect(session.isRevealingIncorrectAnswer)
        #expect(session.submit("나역") == .ignored)
        session.continueAfterIncorrectAnswer()
        #expect(session.current?.target.name == "다역")
        #expect(!session.isRevealingIncorrectAnswer)
    }

    @Test func lastLifeFinishesAfterIncorrectAnswerReveal() {
        let question = SinglePlayerQuestion(
            lineID: "line", routePatternID: "route",
            previous: stations[0], target: stations[1], next: stations[2]
        )
        let session = SinglePlayerSession(questions: [question])

        for _ in 0..<2 {
            #expect(session.submit("오답") == .incorrect)
            session.continueAfterIncorrectAnswer()
        }
        #expect(session.submit("오답") == .incorrect)
        #expect(!session.isFinished)
        #expect(session.finishesAfterReveal)
        session.continueAfterIncorrectAnswer()
        #expect(session.isFinished)
    }

    @Test func pausedSinglePlayerSessionIgnoresInputHintAndTimeout() {
        let question = SinglePlayerQuestion(
            lineID: "line", routePatternID: "route",
            previous: stations[0], target: stations[1], next: stations[2]
        )
        let session = SinglePlayerSession(questions: [question])

        session.pause()
        session.useHint()
        #expect(session.submit("나역") == .ignored)
        #expect(session.expireCurrentQuestion() == .ignored)
        #expect(!session.hintVisible)
        #expect(session.lives == 3)
        #expect(session.score == 0)

        session.resume()
        #expect(session.submit("나역") == .correct)
        #expect(session.score == 100)
    }

    @Test func questionCountdownKeepsRemainingTimeWhilePaused() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var countdown = QuestionCountdown(duration: 15)
        countdown.start(at: start)
        #expect(countdown.remaining(at: start.addingTimeInterval(4)) == 11)

        countdown.pause(at: start.addingTimeInterval(4))
        #expect(countdown.isPaused)
        #expect(countdown.remaining(at: start.addingTimeInterval(60)) == 11)

        countdown.resume(at: start.addingTimeInterval(60))
        #expect(!countdown.isPaused)
        #expect(countdown.remaining(at: start.addingTimeInterval(62)) == 9)
        #expect(countdown.remaining(at: start.addingTimeInterval(100)) == 0)

        countdown.start(at: start.addingTimeInterval(100))
        #expect(countdown.remaining(at: start.addingTimeInterval(100)) == 15)
    }

    @Test func questionTimerStartsOnlyAfterSignTransition() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var stage = QuestionStage()
        stage.enter(.asking, at: start)
        #expect(stage.acceptsAnswer)
        #expect(stage.timeRemaining(at: start.addingTimeInterval(4)) == 11)

        // 정답 공개 중에는 제출 순간의 시간에 멈추고 입력을 받지 않는다.
        let submitted = start.addingTimeInterval(4)
        stage.enter(.correctReveal, at: submitted)
        #expect(!stage.acceptsAnswer)
        #expect(stage.timeRemaining(at: submitted.addingTimeInterval(0.1)) == 11)

        // 전환 중에는 새 문제의 제한 시간이 온전히 보이고 줄지 않는다.
        let slide = submitted.addingTimeInterval(QuestionStage.Phase.correctReveal.duration())
        stage.enter(.sliding, at: slide)
        #expect(!stage.acceptsAnswer)
        #expect(stage.timeRemaining(at: slide.addingTimeInterval(0.2)) == 15)

        let next = slide.addingTimeInterval(QuestionStage.Phase.sliding.duration())
        #expect(stage.phaseRemaining(at: next) <= 0.000_001)
        stage.enter(.asking, at: next)
        #expect(stage.acceptsAnswer)
        #expect(stage.timeRemaining(at: next) == 15)
        #expect(stage.timeRemaining(at: next.addingTimeInterval(1)) == 14)
    }

    @Test(arguments: [QuestionStage.Phase.correctReveal, .incorrectReveal, .sliding])
    func pausingMidTransitionKeepsPhaseAndQuestionTime(phase: QuestionStage.Phase) {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var stage = QuestionStage()
        stage.enter(.asking, at: start)
        let entered = start.addingTimeInterval(5)
        stage.enter(phase, at: entered)
        let shownTime = stage.timeRemaining(at: entered)

        stage.pause(at: entered.addingTimeInterval(0.1))
        let remaining = stage.phaseRemaining(at: entered.addingTimeInterval(0.1))
        #expect(abs(remaining - (phase.duration() - 0.1)) < 0.000_001)
        #expect(stage.phaseRemaining(at: entered.addingTimeInterval(60)) == remaining)
        #expect(stage.timeRemaining(at: entered.addingTimeInterval(60)) == shownTime)

        let resumed = entered.addingTimeInterval(60)
        stage.resume(at: resumed)
        #expect(stage.phase == phase)
        #expect(!stage.acceptsAnswer)
        // 정답 공개 중이었다면 키보드가 다시 올라올 만큼 더 기다렸다가 넘어간다.
        let expected = remaining + (phase == .sliding ? 0 : QuestionStage.keyboardLead)
        #expect(abs(stage.phaseRemaining(at: resumed) - expected) < 0.000_001)
        #expect(stage.phaseRemaining(at: resumed.addingTimeInterval(expected + 0.01)) == 0)
        #expect(stage.timeRemaining(at: resumed.addingTimeInterval(0.05)) == shownTime)
    }

    @Test func pausedQuestionStageRejectsAnswersUntilResumed() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var stage = QuestionStage()
        stage.enter(.asking, at: start)
        stage.pause(at: start.addingTimeInterval(3))
        #expect(!stage.acceptsAnswer)
        #expect(stage.timeRemaining(at: start.addingTimeInterval(30)) == 12)
        stage.resume(at: start.addingTimeInterval(30))
        #expect(stage.acceptsAnswer)
        #expect(stage.timeRemaining(at: start.addingTimeInterval(31)) == 11)
    }

    @Test func reduceMotionSkipsSlideButKeepsTransitionLength() {
        let phases: [QuestionStage.Phase] = [.correctReveal, .sliding]
        let regular = phases.reduce(0) { $0 + $1.duration() }
        let reduced = phases.reduce(0) { $0 + $1.duration(reduceMotion: true) }
        #expect(QuestionStage.Phase.sliding.duration(reduceMotion: true) == 0)
        #expect(abs(regular - reduced) < 0.000_001)
        #expect(regular < 0.5)
    }

    @Test func trainProgressAndScoreTickFollowRemainingTime() {
        let duration = SinglePlayerSession.roundDuration
        #expect(TrainCountdownView.progress(remaining: duration, duration: duration) == 0)
        #expect(TrainCountdownView.progress(remaining: 0, duration: duration) == 1)
        #expect(TrainCountdownView.progress(remaining: -1, duration: duration) == 1)
        #expect(TrainCountdownView.progress(remaining: 1, duration: 0) == 0)

        // 눈금은 점수가 줄기 시작하는 순간(10초 남음)의 열차 위치와 같다.
        let tick = SinglePlayerSession.fullScoreRemainingTime
        #expect(abs(TrainCountdownView.progress(remaining: tick, duration: duration) - 1.0 / 3) < 0.000_001)
        #expect(SinglePlayerSession.points(basePoints: 100, hintUsed: false, remainingTime: tick) == 100)
        #expect(SinglePlayerSession.points(basePoints: 100, hintUsed: false, remainingTime: tick - 0.1) < 100)
    }

    @Test func finalCountdownPulsesGetFasterWithinLastThreeSeconds() {
        let times = FinalCountdownPulse.times
        #expect(times.first == 3)
        #expect(times.allSatisfy { $0 > 0 })
        let gaps = zip(times, times.dropFirst()).map { $0 - $1 }
        #expect(gaps.allSatisfy { $0 > 0.1 })
        #expect(zip(gaps, gaps.dropFirst()).allSatisfy { $0 > $1 })

        #expect(FinalCountdownPulse.count(remaining: 15) == 0)
        #expect(FinalCountdownPulse.count(remaining: 3.01) == 0)
        #expect(FinalCountdownPulse.count(remaining: 3) == 1)
        #expect(FinalCountdownPulse.count(remaining: 0) == times.count)
    }

    @Test func soundEffectsAreShortAndMixWithOtherAudio() async throws {
        for effect in SoundEffect.allCases {
            let player = try AVAudioPlayer(contentsOf: #require(effect.url))
            #expect(player.duration > 0.1 && player.duration < 0.8)
        }
        await SoundPlayer.shared.preload()
        #expect(AVAudioSession.sharedInstance().category == .ambient)
    }

    @Test func keyboardLayoutReducesOnlyVerticalSpacing() {
        let regular = GamePlayLayoutMetrics.regular
        let compact = GamePlayLayoutMetrics.keyboardPresented

        #expect(compact.totalVerticalSpacing < regular.totalVerticalSpacing)
        #expect(compact.statusTop > 0)
        #expect(compact.promptSpacing > 0)
        #expect(compact.promptBottom > 0)
    }
}
