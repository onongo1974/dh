import SwiftUI

// MARK: - 데모 카메라 시뮬레이션

/// 데모 모드에서 9초마다 단속카메라 제한속도를 바꾸며 접근하는 상태를 만듭니다.
enum DemoCameraCycle {
    static let limits = [50, 60, 80, 30, 70]
    static let cycle: TimeInterval = 9

    static func state(at date: Date, active: Bool) -> CameraDisplayState {
        guard active else { return .inactive }
        let t = date.timeIntervalSinceReferenceDate
        let index = Int(t / cycle) % limits.count
        let fraction = (t.truncatingRemainder(dividingBy: cycle)) / cycle
        let distance = Int((1 - fraction) * 240) + 20
        let limit = limits[index]
        return CameraDisplayState(
            active: true,
            limit: limit,
            distanceM: distance,
            kind: index == 2 ? "구간단속" : "단속카메라",
            variable: false,
            sdkViolation: false
        )
    }
}

// MARK: - 가상 지도 (데모 모드 / 길안내 대기 배경)

/// 실제 카카오내비 지도 대신 어두운 스타일의 도로·경로선·자차를 그리는 가상 지도.
/// 데모 모드에서는 앱 키 없이도 이 화면 위에서 HUD 배치를 그대로 미리 볼 수 있습니다.
struct DemoMapView: View {
    let speedKph: Double
    let guidanceActive: Bool
    var animated: Bool = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let w = size.width
                let h = size.height
                guard w > 1, h > 1 else { return }

                // 1) 배경
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.070, green: 0.098, blue: 0.128),
                            Color(red: 0.040, green: 0.058, blue: 0.082),
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )

                // 2) 도로망 격자
                let vLines: [CGFloat] = [0.0, 0.16, 0.40, 0.65, 0.88, 1.0]
                let hLines: [CGFloat] = [0.0, 0.14, 0.34, 0.55, 0.76, 0.94, 1.0]
                let roadW: CGFloat = max(20, w * 0.066)
                let blockA = Color(red: 0.086, green: 0.118, blue: 0.152)
                let blockB = Color(red: 0.076, green: 0.104, blue: 0.136)

                for i in 0..<(vLines.count - 1) {
                    for j in 0..<(hLines.count - 1) {
                        let x0 = vLines[i] * w + roadW / 2
                        let x1 = vLines[i + 1] * w - roadW / 2
                        let y0 = hLines[j] * h + roadW / 2
                        let y1 = hLines[j + 1] * h - roadW / 2
                        guard x1 > x0 + 4, y1 > y0 + 4 else { continue }
                        let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                        context.fill(
                            Path(roundedRect: rect, cornerRadius: 8),
                            with: .color((i + j) % 2 == 0 ? blockA : blockB)
                        )
                    }
                }

                let roadColor = Color(red: 0.118, green: 0.156, blue: 0.204)
                for i in 1..<(vLines.count - 1) {
                    var line = Path()
                    let x = vLines[i] * w
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: h))
                    context.stroke(line, with: .color(roadColor), style: StrokeStyle(lineWidth: roadW, lineCap: .butt))
                    context.stroke(
                        line,
                        with: .color(Color.white.opacity(0.07)),
                        style: StrokeStyle(lineWidth: 1.4, dash: [9, 12])
                    )
                }
                for j in 1..<(hLines.count - 1) {
                    var line = Path()
                    let y = hLines[j] * h
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: w, y: y))
                    context.stroke(line, with: .color(roadColor), style: StrokeStyle(lineWidth: roadW, lineCap: .butt))
                    context.stroke(
                        line,
                        with: .color(Color.white.opacity(0.07)),
                        style: StrokeStyle(lineWidth: 1.4, dash: [9, 12])
                    )
                }

                // 3) 도로 이름 (은은하게)
                context.draw(
                    Text("구로대로")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.24)),
                    at: CGPoint(x: 0.54 * w, y: 0.76 * h + 20)
                )
                context.draw(
                    Text("디지털로")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.22)),
                    at: CGPoint(x: 0.16 * w + 20, y: 0.46 * h)
                )

                // 4) 경로선
                let routePoints: [CGPoint] = [
                    CGPoint(x: 0.40, y: 1.06),
                    CGPoint(x: 0.40, y: 0.76),
                    CGPoint(x: 0.40, y: 0.55),
                    CGPoint(x: 0.65, y: 0.55),
                    CGPoint(x: 0.65, y: 0.34),
                    CGPoint(x: 0.65, y: 0.14),
                    CGPoint(x: 0.54, y: 0.05),
                ].map { CGPoint(x: $0.x * w, y: $0.y * h) }

                var route = Path()
                route.move(to: routePoints[0])
                for k in 1..<routePoints.count {
                    let p = routePoints[k]
                    if k < routePoints.count - 1 {
                        let prev = routePoints[k - 1]
                        let next = routePoints[k + 1]
                        let v1 = CGPoint(x: p.x - prev.x, y: p.y - prev.y)
                        let v2 = CGPoint(x: next.x - p.x, y: next.y - p.y)
                        let l1 = max(1, (v1.x * v1.x + v1.y * v1.y).squareRoot())
                        let l2 = max(1, (v2.x * v2.x + v2.y * v2.y).squareRoot())
                        let r = min(24, min(l1, l2) / 2.2)
                        let a = CGPoint(x: p.x - v1.x / l1 * r, y: p.y - v1.y / l1 * r)
                        let b = CGPoint(x: p.x + v2.x / l2 * r, y: p.y + v2.y / l2 * r)
                        route.addLine(to: a)
                        route.addQuadCurve(to: b, control: p)
                    } else {
                        route.addLine(to: p)
                    }
                }

                let routeColor = Color(red: 0.22, green: 0.58, blue: 1.0)
                let alpha: Double = guidanceActive ? 1.0 : 0.32
                context.stroke(
                    route,
                    with: .color(routeColor.opacity(0.26 * alpha)),
                    style: StrokeStyle(lineWidth: max(28, w * 0.080), lineCap: .round, lineJoin: .round)
                )
                context.stroke(
                    route,
                    with: .color(routeColor.opacity(alpha)),
                    style: StrokeStyle(lineWidth: max(15, w * 0.046), lineCap: .round, lineJoin: .round)
                )
                if animated {
                    let flow = (20 + speedKph * 2.4) * t
                    context.stroke(
                        route,
                        with: .color(Color.white.opacity(0.55 * alpha)),
                        style: StrokeStyle(
                            lineWidth: max(3, w * 0.011),
                            lineCap: .round,
                            dash: [5, 22],
                            dashPhase: -CGFloat(flow.truncatingRemainder(dividingBy: 27))
                        )
                    )
                }

                // 목적지 표시
                if let goal = routePoints.last {
                    context.fill(
                        Path(ellipseIn: CGRect(x: goal.x - 9, y: goal.y - 9, width: 18, height: 18)),
                        with: .color(Color.white.opacity(alpha))
                    )
                    context.fill(
                        Path(ellipseIn: CGRect(x: goal.x - 4, y: goal.y - 4, width: 8, height: 8)),
                        with: .color(routeColor.opacity(alpha))
                    )
                }

                // 5) 자차 마커
                let car = CGPoint(x: 0.40 * w, y: 0.87 * h)
                if animated {
                    let pulse = (sin(t * 3.0) + 1) / 2
                    let ringR: CGFloat = 26 + CGFloat(pulse) * 20
                    context.stroke(
                        Path(ellipseIn: CGRect(x: car.x - ringR, y: car.y - ringR, width: ringR * 2, height: ringR * 2)),
                        with: .color(routeColor.opacity(0.35 * (1 - pulse))),
                        style: StrokeStyle(lineWidth: 2)
                    )
                }
                var arrow = Path()
                arrow.move(to: CGPoint(x: car.x, y: car.y - 21))
                arrow.addLine(to: CGPoint(x: car.x + 14, y: car.y + 15))
                arrow.addLine(to: CGPoint(x: car.x, y: car.y + 7))
                arrow.addLine(to: CGPoint(x: car.x - 14, y: car.y + 15))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(Color(red: 0.32, green: 0.76, blue: 1.0).opacity(guidanceActive ? 1.0 : 0.6)))
                context.stroke(arrow, with: .color(Color.white.opacity(0.95)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
        }
        .background(Theme.background)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - 실제 카카오내비 지도 호스트 (KNNaviView)

/// KNNaviBridge 가 만든 KNNaviView(전체 화면 카카오내비 지도 UI)를 담는 컨테이너.
struct KakaoNaviHostView: UIViewRepresentable {
    @EnvironmentObject private var navi: KakaoNaviManager

    final class NaviContainerView: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            subviews.first?.frame = bounds
        }
    }

    func makeUIView(context: Context) -> NaviContainerView {
        let view = NaviContainerView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: NaviContainerView, context: Context) {
        navi.attachNaviView(to: uiView)
    }
}

// MARK: - 속도 + 회생제동 원형 게이지 + 단속카메라 HUD

/// 회색 원형 게이지 안에 얇은 글씨의 현재 속도를 넣고,
/// 회생제동(출력 파워 < 0 kW) 강도를 같은 원 위에 초록색 호로 보여 줍니다.
/// `showsCameraBadge`가 false이면 단속카메라 표지를 그리지 않습니다.
/// (실제 카카오내비 길안내 중에는 카카오내비 자체 단속 표지와 겹치지 않도록 숨김)
struct SpeedHUDView: View {
    /// 게이지 원 지름(pt).
    static let gaugeDiameter: CGFloat = 110
    /// 회생제동 호를 100%로 채우는 기준 출력(모델 Y RWD 최대 회생제동 ≈ 65 kW).
    static let regenFullScaleKw: Double = 65.0

    let speedKph: Double
    /// 양수 = 구동 출력(kW), 음수 = 회생제동(kW).
    let powerKw: Double
    let camera: CameraDisplayState
    let overspeed: Bool
    var showsCameraBadge: Bool = true

    private var roundedSpeed: Int { Int(speedKph.rounded()) }

    /// 0...1 회생제동 강도. 회생제동이 아니면 0.
    private var regenRatio: Double {
        guard powerKw < 0 else { return 0 }
        return min(max(-powerKw / Self.regenFullScaleKw, 0), 1)
    }

    private var regenColor: Color { Color(red: 0.18, green: 0.85, blue: 0.42) }
    private var gaugeTrackColor: Color { Color(white: 0.66).opacity(0.55) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            speedGauge
            if showsCameraBadge {
                CameraLimitBadge(camera: camera, overspeed: overspeed)
            }
        }
    }

    private var speedGauge: some View {
        ZStack {
            // 어두운 반투명 바탕 — 어떤 지도 색 위에서도 숫자가 또렷하게
            Circle()
                .fill(Color.black.opacity(0.62))
            // 회색 게이지 원
            Circle()
                .stroke(gaugeTrackColor, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
            // 회생제동 초록색 호 — 12시 방향에서 시계 방향으로 강도만큼만 채움
            Circle()
                .trim(from: 0, to: CGFloat(max(regenRatio, 0.001)))
                .stroke(regenColor, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                .shadow(color: regenColor.opacity(0.45), radius: 3)
                .opacity(regenRatio > 0.005 ? 1 : 0)
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.18), value: regenRatio)
            VStack(spacing: -3) {
                Text("\(roundedSpeed)")
                    .font(.system(size: 52, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                    .foregroundStyle(overspeed ? Color(red: 1.0, green: 0.42, blue: 0.36) : Color.white)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.15), value: roundedSpeed)
                Text("km/h")
                    .font(.system(size: 10.5, weight: .regular, design: .rounded))
                    .tracking(0.4)
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 3)
        }
        .frame(width: Self.gaugeDiameter, height: Self.gaugeDiameter)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var text = "속도 \(roundedSpeed) 킬로미터 매 시"
        if regenRatio > 0.005 {
            text += ", 회생제동 \(Int((regenRatio * 100).rounded()))퍼센트"
        }
        return text
    }
}

/// 한국 단속카메라 표지 스타일: 흰 바탕 + 빨간 원 테두리 + 검정 숫자.
/// 카메라 정보가 없으면 흐리게 '–' 로 표시하고, 제한속도 초과 시 붉게 번쩍입니다.
struct CameraLimitBadge: View {
    let camera: CameraDisplayState
    let overspeed: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(Color.white)
                Circle()
                    .strokeBorder(Color(red: 0.85, green: 0.11, blue: 0.11), lineWidth: 7)
                Text(camera.active ? "\(camera.limit)" : "–")
                    .font(.system(size: camera.limit >= 100 ? 22 : 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(camera.active ? Color.black : Color.black.opacity(0.35))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            .frame(width: 64, height: 64)
            .opacity(camera.active ? 1 : 0.5)
            .shadow(
                color: overspeed ? Color(red: 1.0, green: 0.22, blue: 0.16).opacity(0.95) : Color.black.opacity(0.35),
                radius: overspeed ? 13 : 6,
                y: 2
            )
            .overlay(
                Circle()
                    .stroke(Color(red: 1.0, green: 0.28, blue: 0.22), lineWidth: overspeed ? 3 : 0)
                    .padding(-4)
            )
            // 과속 여부(빨간 링·그림자)에만 애니메이션 적용 — 거리 숫자 변경 시 교차 페이드(겹침) 방지
            .animation(.easeInOut(duration: 0.2), value: overspeed)

            if camera.active {
                Text(caption)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.identity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var caption: String {
        let kind = camera.kind.isEmpty ? "단속" : camera.kind
        guard camera.distanceM >= 0 else { return kind }
        let distanceText: String
        if camera.distanceM >= 1000 {
            distanceText = String(format: "%.1fkm", Double(camera.distanceM) / 1000)
        } else {
            distanceText = "\(camera.distanceM)m"
        }
        return "\(kind) \(distanceText)"
    }

    private var accessibilityText: String {
        guard camera.active else { return "단속카메라 정보 없음" }
        let base = "\(camera.kind.isEmpty ? "단속카메라" : camera.kind) 제한속도 시속 \(camera.limit) 킬로미터"
        return overspeed ? base + ", 과속" : base
    }
}

// MARK: - 초소형 기어 · 배터리 표시

/// 정말 작게 자리만 차지하는 기어(P/R/N/D) · 배터리(%) 알약. 상태 점을 함께 표시합니다.
struct TinyGearBatteryPill: View {
    let gear: Gear
    let batteryPercent: Double?
    let isCharging: Bool
    let status: ConnectionStatus

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text(gear.rawValue)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(gearColor)
            Text("·")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.4))
            Image(systemName: batterySymbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(batteryColor)
            Text(batteryText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.9))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.black.opacity(0.42)))
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("기어 \(gear.rawValue), 배터리 \(batteryText), \(status.label)")
    }

    private var batteryText: String {
        guard let batteryPercent = batteryPercent else { return "–%" }
        return "\(Int(batteryPercent.rounded()))%"
    }

    private var batterySymbol: String {
        guard let batteryPercent = batteryPercent else { return "battery.0" }
        if isCharging { return "bolt.fill" }
        if batteryPercent >= 87 { return "battery.100" }
        if batteryPercent >= 62 { return "battery.75" }
        if batteryPercent >= 37 { return "battery.50" }
        if batteryPercent >= 12 { return "battery.25" }
        return "battery.0"
    }

    private var batteryColor: Color {
        guard let batteryPercent = batteryPercent else { return Theme.textTertiary }
        if isCharging { return Theme.green }
        if batteryPercent < 15 { return Theme.red }
        return Color.white.opacity(0.85)
    }

    private var gearColor: Color {
        switch gear {
        case .d: return Theme.green
        case .r: return Theme.amber
        case .n: return Theme.accent
        case .p: return Color.white.opacity(0.85)
        case .unknown: return Theme.textTertiary
        }
    }

    private var statusColor: Color {
        switch status {
        case .connected: return Theme.green
        case .scanning, .connecting, .pairing: return Theme.amber
        case .demo: return Theme.accent
        case .disconnected: return Theme.textTertiary
        case .failed: return Theme.red
        }
    }
}

// MARK: - 떠 있는 컨트롤

/// 지도 위에 은은하게 떠 있는 원형 아이콘 버튼 (설정 · 검색 · 안내 시작/종료 등).
struct FloatingIconButton: View {
    let systemName: String
    var tint: Color = .white
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(Color.black.opacity(0.30))
                        Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.6)
                    }
                )
                .shadow(color: .black.opacity(0.30), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// 차량 원터치 제어(잠금·트렁크·프렁크·공조)용 작은 버튼.
struct CompactControlButton: View {
    let title: String
    let systemImage: String
    let isOn: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? tint : Color.white)
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(width: 50, height: 48)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isOn ? tint.opacity(0.18) : Color.black.opacity(0.30))
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isOn ? tint.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// 하단 가운데에 붙는 작은 목적지·남은 거리 칩.
struct RouteSummaryChip: View {
    let text: String
    let isDemo: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isDemo ? "sparkles" : "location.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.black.opacity(0.46)))
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
        .accessibilityLabel(text)
    }
}
