#!/usr/bin/env python3
"""게임 효과음을 직접 합성해 RememberSubway/Resources/Sounds/에 WAV로 저장한다.

표준 라이브러리만 쓰며 실행할 때마다 같은 파일이 나온다(잡음 시드 고정).
모두 이 스크립트로 만든 창작 음이며 실제 운영기관의 안내음·멜로디를 따르지 않는다.

사용법: python3 Tools/make_sounds.py
"""

import array
import math
import random
import sys
import wave
from pathlib import Path

RATE = 32_000
OUTPUT = Path(__file__).resolve().parent.parent / "RememberSubway" / "Resources" / "Sounds"


def silence(seconds):
    return [0.0] * int(RATE * seconds)


def envelope(t, length, attack, decay):
    """부드러운 시작(코사인) + 지수 감쇠 + 끝 12ms 페이드."""
    rise = 0.5 - 0.5 * math.cos(math.pi * min(t / attack, 1))
    fall = math.exp(-max(t - attack, 0) / decay)
    return rise * fall * min(1, (length - t) / 0.012)


def add_tone(buffer, start, length, frequency, gain, attack, decay, partials=((1, 1.0),), end_frequency=None):
    """배음을 더한 음. end_frequency가 있으면 그 음높이까지 지수적으로 미끄러진다."""
    phase = 0.0
    offset = int(RATE * start)
    for index in range(int(RATE * length)):
        t = index / RATE
        current = frequency
        if end_frequency:
            current *= (end_frequency / frequency) ** (t / length)
        phase += 2 * math.pi * current / RATE
        value = sum(level * math.sin(phase * multiple) for multiple, level in partials)
        buffer[offset + index] += gain * envelope(t, length, attack, decay) * value


def add_noise(buffer, start, length, gain, cutoff_from, cutoff_to, shape, seed):
    """차단 주파수가 움직이는 저역 통과 잡음(1차 필터 두 번)."""
    generator = random.Random(seed)
    offset = int(RATE * start)
    first = second = 0.0
    for index in range(int(RATE * length)):
        t = index / RATE
        progress = t / length
        cutoff = cutoff_from * (cutoff_to / cutoff_from) ** progress
        alpha = 1 - math.exp(-2 * math.pi * cutoff / RATE)
        first += alpha * (generator.uniform(-1, 1) - first)
        second += alpha * (first - second)
        buffer[offset + index] += gain * shape(progress) * second


def arrival():
    """정답: 밝게 올라가는 두 음."""
    buffer = silence(0.62)
    bell = ((1, 1.0), (2, 0.28), (3, 0.10))
    add_tone(buffer, 0.00, 0.34, 880.0, 0.8, 0.006, 0.11, bell)
    add_tone(buffer, 0.10, 0.52, 1318.5, 1.0, 0.006, 0.16, bell)
    return buffer, 0.50


def brake():
    """오답·시간 초과: 낮고 부드럽게 내려가는 음과 옅은 마찰음."""
    buffer = silence(0.60)
    add_tone(buffer, 0.00, 0.60, 392.0, 1.0, 0.03, 0.28, ((1, 1.0), (2, 0.35), (3, 0.12)), end_frequency=196.0)
    add_noise(buffer, 0.00, 0.50, 0.9, 1_800, 400, lambda p: math.sin(math.pi * p) ** 2, seed=7)
    return buffer, 0.42


def door():
    """출발: 문이 닫히는 바람 소리, 가벼운 '툭', 짧은 신호음."""
    buffer = silence(0.74)
    add_noise(buffer, 0.00, 0.36, 2.2, 500, 2_600, lambda p: math.sin(math.pi * p ** 1.5) ** 2, seed=11)
    add_tone(buffer, 0.32, 0.16, 190.0, 0.9, 0.004, 0.035, ((1, 1.0), (2, 0.4)), end_frequency=120.0)
    add_tone(buffer, 0.42, 0.32, 740.0, 0.5, 0.008, 0.09, ((1, 1.0), (2, 0.2)))
    return buffer, 0.45


def write(name, buffer, peak):
    loudest = max(abs(value) for value in buffer)
    samples = array.array("h", (round(value / loudest * peak * 32_767) for value in buffer))
    if sys.byteorder == "big":
        samples.byteswap()
    path = OUTPUT / f"{name}.wav"
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(samples.tobytes())
    rms = math.sqrt(sum(value * value for value in samples) / len(samples)) / 32_767
    print(f"{path.name}: {len(samples) / RATE:.2f}s, peak {peak:.2f}, rms {rms:.3f}, {path.stat().st_size / 1024:.0f}KB")


if __name__ == "__main__":
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for sound in (arrival, brake, door):
        write(sound.__name__, *sound())
