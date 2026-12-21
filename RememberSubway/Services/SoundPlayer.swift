import AVFoundation

/// 게임 효과음. 파일은 `Tools/make_sounds.py`로 직접 합성한다.
enum SoundEffect: String, CaseIterable, Sendable {
    /// 정답
    case arrival
    /// 오답·시간 초과
    case brake
    /// 카운트다운이 끝나고 출발
    case door

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "wav") }
}

/// 효과음 재생기. 파일 읽기와 오디오 세션 준비를 메인 스레드 밖(액터)에서 처리한다.
/// 소리는 보조 피드백이므로 준비나 재생에 실패하면 조용히 넘어간다.
actor SoundPlayer {
    static let shared = SoundPlayer()

    private var players: [SoundEffect: AVAudioPlayer] = [:]

    /// 게임 화면이 열릴 때 미리 읽어 첫 재생이 늦지 않게 한다.
    func preload() {
        guard players.isEmpty else { return }
        // ambient: 무음 스위치를 따르고, 듣고 있던 음악·팟캐스트를 끊지 않는다.
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        for effect in SoundEffect.allCases {
            guard let url = effect.url, let player = try? AVAudioPlayer(contentsOf: url) else { continue }
            player.prepareToPlay()
            players[effect] = player
        }
    }

    nonisolated func play(_ effect: SoundEffect) {
        Task { await start(effect) }
    }

    private func start(_ effect: SoundEffect) {
        preload()
        guard let player = players[effect] else { return }
        player.currentTime = 0
        player.play()
    }
}
