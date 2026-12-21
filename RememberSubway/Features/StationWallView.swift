import SwiftUI
import UIKit

/// 지하철역 승강장 벽 배경. 엇갈려 쌓은 타일 무늬를 한 번만 그려 두고 반복해서 깐다.
/// 무늬는 화면 좌표에 맞춰 깔려, 하단 버튼 영역처럼 따로 그린 조각도 뒤의 벽과 이어져 보인다.
struct StationWallView: View {
    /// 게임 화면에서만 아래쪽에 승강장 바닥과 점자블록을 깐다.
    var showsPlatform = false

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let size = StationWallPattern.size
            let offsetX = -Self.remainder(origin.x, size.width)
            let offsetY = -Self.remainder(origin.y, size.height)

            Image(uiImage: StationWallPattern.image)
                .resizable(resizingMode: .tile)
                .frame(width: proxy.size.width - offsetX, height: proxy.size.height - offsetY)
                .offset(x: offsetX, y: offsetY)
        }
        .clipped()
        .overlay(alignment: .bottom) { if showsPlatform { StationPlatformView() } }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// 음수 좌표에서도 0 이상인 나머지.
    private static func remainder(_ value: CGFloat, _ divisor: CGFloat) -> CGFloat {
        let result = value.truncatingRemainder(dividingBy: divisor)
        return result < 0 ? result + divisor : result
    }
}

/// 벽 아래 걸레받이, 노란 점자블록, 승강장 바닥.
private struct StationPlatformView: View {
    var body: some View {
        VStack(spacing: 0) {
            SubwayTheme.wallBase.frame(height: 6)
            SubwayTheme.platformFloor.frame(height: 10)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(SubwayTheme.tactilePaving))
                let step: CGFloat = 11
                for row in 0..<2 {
                    for column in 0...Int(size.width / step) {
                        let center = CGPoint(x: step * (CGFloat(column) + 0.5), y: step * (CGFloat(row) + 0.5))
                        let dot = CGRect(x: center.x - 2.75, y: center.y - 2.75, width: 5.5, height: 5.5)
                        context.fill(Path(ellipseIn: dot), with: .color(SubwayTheme.tactileDot))
                    }
                }
            }
            .frame(height: 22)
            SubwayTheme.platformFloor.frame(height: 134)
        }
    }
}

/// 표지판 뒤로 벽을 가로지르는 노선 색 띠.
struct StationWallStripe: View {
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            color.opacity(0.45).frame(height: 14)
            color.opacity(0.45).frame(height: 3)
        }
        .padding(.top, 7)
        .accessibilityHidden(true)
    }
}

private enum StationWallPattern {
    private static let tile = CGSize(width: 72, height: 36)
    private static let columns = 4
    private static let rows = 4
    /// 타일마다 밝기를 조금씩 달리해 구운 타일처럼 보이게 한다. 글자가 읽히도록 차이는 아주 작게 둔다.
    private static let shades: [[CGFloat]] = [
        [0.972, 0.978, 0.969, 0.975],
        [0.976, 0.970, 0.974, 0.979],
        [0.969, 0.975, 0.979, 0.971],
        [0.977, 0.973, 0.970, 0.975]
    ]

    static let size = CGSize(width: tile.width * CGFloat(columns), height: tile.height * CGFloat(rows))

    static let image: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            // 벽 위에 글자가 바로 놓이므로 줄눈은 타일보다 살짝만 어둡게 한다.
            UIColor(red: 0.918, green: 0.934, blue: 0.942, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for row in 0..<rows {
                let shift = row.isMultiple(of: 2) ? 0 : -tile.width / 2
                for column in 0...columns {
                    let shade = shades[row][column % columns]
                    let rect = CGRect(
                        x: CGFloat(column) * tile.width + shift,
                        y: CGFloat(row) * tile.height,
                        width: tile.width,
                        height: tile.height
                    ).insetBy(dx: 0.75, dy: 0.75)
                    let path = UIBezierPath(roundedRect: rect, cornerRadius: 1.5)
                    UIColor(red: shade - 0.012, green: shade, blue: shade + 0.006, alpha: 1).setFill()
                    path.fill()
                    // 위쪽 모서리에 조명이 비친 윤기.
                    // context.fill은 섞지 않고 덮어쓰므로, 반투명 색을 쓰면 회색 선이 된다.
                    UIColor(white: 0.99, alpha: 1).setFill()
                    context.fill(CGRect(x: rect.minX + 1.5, y: rect.minY, width: rect.width - 3, height: 1))
                }
            }
        }
    }()
}
