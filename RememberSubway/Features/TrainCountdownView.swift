import SwiftUI

/// 남은 시간을 선로 위 열차로 보여 준다. 시간이 흐르면 이전 역 끝에서 다음 역 끝으로 달린다.
/// 장식이므로 VoiceOver에는 숨기고, 남은 시간은 옆의 초 표시가 읽어 준다.
struct TrainCountdownView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let remaining: TimeInterval
    let duration: TimeInterval
    let color: Color
    /// 열차 창문 색(노선색 위 전경색).
    let detail: Color
    /// 점수가 줄기 시작하는 남은 시간. 없으면 눈금을 그리지 않는다.
    var tickRemaining: TimeInterval?
    /// 남은 시간이 갱신되는 간격. 그 사이를 선형으로 이어 부드럽게 달린다.
    let updateInterval: TimeInterval

    private static let trainSize = CGSize(width: 34, height: 16)
    private static let height: CGFloat = 28
    /// 뷰 위쪽에서 선로 가운데까지의 거리. 옆에 놓는 글자를 선로와 맞출 때 쓴다.
    static let railCenterY: CGFloat = height - 5

    /// 남은 시간에 해당하는 선로 위 위치(0 = 이전 역, 1 = 다음 역).
    static func progress(remaining: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        return min(max(1 - remaining / duration, 0), 1)
    }

    var body: some View {
        // Reduce Motion: 미끄러지듯 달리지 않고 1초 단위로 자리만 옮긴다.
        let shownRemaining = reduceMotion ? remaining.rounded(.up) : remaining
        let progress = Self.progress(remaining: shownRemaining, duration: duration)

        GeometryReader { proxy in
            let inset = Self.trainSize.width / 2
            let track = max(0, proxy.size.width - inset * 2)
            let railY = Self.railCenterY

            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(color.opacity(0.28))
                    .frame(width: track, height: 4)
                    .position(x: proxy.size.width / 2, y: railY)
                Capsule()
                    .fill(color)
                    .frame(width: track * progress, height: 4)
                    .position(x: inset + track * progress / 2, y: railY)
                if let tickRemaining {
                    Capsule()
                        .fill(SubwayTheme.muted)
                        .frame(width: 2, height: 12)
                        .position(
                            x: inset + track * Self.progress(remaining: tickRemaining, duration: duration),
                            y: railY
                        )
                }
                stationDot.position(x: inset, y: railY)
                stationDot.position(x: inset + track, y: railY)
                train.position(x: inset + track * progress, y: railY - 2 - Self.trainSize.height / 2)
            }
            .animation(reduceMotion ? nil : .linear(duration: updateInterval), value: progress)
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    private var stationDot: some View {
        Circle()
            .fill(SubwayTheme.stationSurface)
            .stroke(color, lineWidth: 2.5)
            .frame(width: 8, height: 8)
    }

    /// 오른쪽으로 달리는 둥근 전동차 한 량.
    private var train: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 5,
            bottomLeadingRadius: 3,
            bottomTrailingRadius: 4,
            topTrailingRadius: 10,
            style: .continuous
        )
        .fill(color)
        .frame(width: Self.trainSize.width, height: Self.trainSize.height)
        .overlay(alignment: .topLeading) {
            HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .frame(width: 5.5, height: 5.5)
                }
                UnevenRoundedRectangle(topLeadingRadius: 1.5, bottomLeadingRadius: 1.5, bottomTrailingRadius: 1.5, topTrailingRadius: 5, style: .continuous)
                    .frame(width: 5, height: 5.5)
            }
            .foregroundStyle(detail.opacity(0.92))
            .padding(.leading, 3.5)
            .padding(.top, 3.5)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(detail.opacity(0.55))
                .frame(height: 1.5)
                .padding(.bottom, 3)
        }
    }
}

/// 자릿수가 바뀌어도 폭이 변하지 않는 초 표시. 가장 넓은 값(제한 시간)의 자리를 미리 잡는다.
struct CountdownSecondsLabel: View {
    let text: String
    let widestText: String
    let remaining: TimeInterval

    var body: some View {
        Label(widestText, systemImage: "timer")
            .hidden()
            .overlay(alignment: .leading) { Label(text, systemImage: "timer") }
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppLocalization.format("accessibility.timeRemaining.format", Int(remaining.rounded(.up))))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// 마지막 3초의 가벼운 햅틱. 남은 시간이 줄수록 간격이 짧아진다.
enum FinalCountdownPulse {
    /// 울리는 시점의 남은 시간(초).
    static let times: [TimeInterval] = [3, 2.4, 1.86, 1.38, 0.96, 0.6, 0.3]

    /// 남은 시간이 여기까지 왔을 때 지나온 울림 수.
    static func count(remaining: TimeInterval) -> Int {
        times.count { remaining <= $0 }
    }
}

extension View {
    /// `isActive`가 꺼지면(제출·일시정지·정답 공개) 곧바로 멈춘다.
    func finalCountdownHaptics(remaining: TimeInterval, isActive: Bool) -> some View {
        sensoryFeedback(.impact(weight: .light), trigger: FinalCountdownPulse.count(remaining: remaining)) { old, new in
            isActive && new > old && remaining > 0
        }
    }
}
