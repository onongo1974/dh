import SwiftUI

// MARK: - 데모 안내 샘플 (v3 클러스터 레이아웃 미리보기)

/// 데모 모드에서 TBT 카드·차선 안내를 사용자 승인 목업과 똑같이 보여 주기 위한 샘플 값.
enum DemoGuidanceSample {
    static let rgCode = 2               // 우회전
    static let distanceM = 320
    static let roadName = "영동대로"
    static let laneDistanceM = 450
    static let lanes: [LaneArrowItem] = [
        LaneArrowItem(symbol: "arrow.turn.up.left", suggested: false),
        LaneArrowItem(symbol: "arrow.up", suggested: true),
        LaneArrowItem(symbol: "arrow.up", suggested: true),
        LaneArrowItem(symbol: "arrow.turn.up.right", suggested: false),
    ]
}

/// 차선 안내 화살표 한 칸.
struct LaneArrowItem: Equatable {
    let symbol: String
    let suggested: Bool
}

// MARK: - 회전 코드 → 화살표

/// KNRGCode (KNSDKDef.h) 값을 방향 화살표 SF Symbol 로 바꿉니다.
enum TurnArrow {
    static func symbol(for rgCode: Int) -> String {
        switch rgCode {
        case 1, 8, 11, 43, 46, 48, 63, 66, 82, 87, 88, 91, 92:
            return "arrow.turn.up.left"
        case 2, 9, 12, 44, 47, 49, 68, 83, 89, 90, 93, 94:
            return "arrow.turn.up.right"
        case 3:
            return "arrow.uturn.down"
        case 5:
            return "arrow.up.left"
        case 6:
            return "arrow.up.right"
        case 30...41, 70...81:
            return "arrow.triangle.turn.up.right.diamond.fill"
        default:
            return "arrow.up"
        }
    }
}

/// KNLane_LaneInfo.turnType → 차선 화살표.
/// turnType 은 SDK에 공개 열거형이 없어 비트마스크로 추정합니다: 1=좌회전, 2=직진, 4=우회전, 8=유턴.
enum LaneArrowSymbol {
    static func symbol(forTurnType type: Int) -> String {
        let left = type & 1 != 0
        let straight = type & 2 != 0
        let right = type & 4 != 0
        let uTurn = type & 8 != 0
        if uTurn && !straight { return "arrow.uturn.down" }
        if left && !straight && !right { return "arrow.turn.up.left" }
        if right && !straight && !left { return "arrow.turn.up.right" }
        if left && straight && !right { return "arrow.turn.up.left" }
        if right && straight && !left { return "arrow.turn.up.right" }
        return "arrow.up"
    }
}

// MARK: - 공용 스타일

/// 다크 글래스(블러 + 반투명 검정 + 얇은 테두리) 배경.
struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.black.opacity(0.52))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
            }
    }
}

/// 가로 페이드(검정 → 투명) 왼쪽 클러스터 패널.
struct LeftClusterFade: View {
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.98), location: 0.00),
                    .init(color: Color.black.opacity(0.96), location: 0.56),
                    .init(color: Color.black.opacity(0.78), location: 0.76),
                    .init(color: Color.black.opacity(0.34), location: 0.90),
                    .init(color: Color.black.opacity(0.00), location: 1.00),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: width)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 왼쪽 위 상태 바 (시간 · 외기 · 실내 온도)

struct ClusterStatusBar: View {
    let exteriorTempC: Double?
    let interiorTempC: Double?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "a h:mm"
        return formatter
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(Self.timeFormatter.string(from: context.date))
                    .font(.system(size: 27, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .fixedSize()
                Text(Self.tempText(exteriorTempC, withUnit: true))
                    .font(.system(size: 21, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .fixedSize()
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "car.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.68))
                    Text(Self.tempText(interiorTempC, withUnit: false))
                        .font(.system(size: 19, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.88))
                        .fixedSize()
                }
            }
            .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
        }
        .accessibilityElement(children: .combine)
    }

    static func tempText(_ value: Double?, withUnit: Bool) -> String {
        guard let value, value.isFinite else { return withUnit ? "--°C" : "--°" }
        return "\(Int(value.rounded()))°\(withUnit ? "C" : "")"
    }
}

// MARK: - 원형 속도계 (v3 · 왼쪽 클러스터)

/// 얇은 회색 링 + 눈금, 큰 흰 숫자 속도, 왼쪽 REGEN(초록 호)·오른쪽 POWER(파랑 호),
/// 아래쪽 P R N D 기어 캡슐을 한 원 안에 담은 컴팩트 게이지.
struct ClusterSpeedGauge: View {
    let speedKph: Double
    /// 양수 = 구동 출력(kW), 음수 = 회생제동(kW).
    let powerKw: Double
    let gear: Gear
    let overspeed: Bool
    let diameter: CGFloat

    /// 회생제동 호를 100%로 채우는 기준 출력(모델 Y RWD 최대 회생제동 ≈ 65 kW).
    static let regenFullScaleKw: Double = 65.0
    /// POWER 호를 100%로 채우는 기준 출력(모델 Y RWD 최대 출력 ≈ 200 kW).
    static let powerFullScaleKw: Double = 200.0
    /// 좌·우 호가 차지하는 원 둘레 비율(각 약 86°).
    private static let arcSpan: Double = 0.24

    private var roundedSpeed: Int { Int(speedKph.rounded()) }

    private var regenRatio: Double {
        guard powerKw < 0 else { return 0 }
        return min(max(-powerKw / Self.regenFullScaleKw, 0), 1)
    }

    private var powerRatio: Double {
        guard powerKw > 0 else { return 0 }
        return min(max(powerKw / Self.powerFullScaleKw, 0), 1)
    }

    private var regenColor: Color { Theme.regenGreen }
    private var powerGradient: LinearGradient {
        LinearGradient(colors: [Theme.powerBlue, Theme.powerCyan],
                       startPoint: .bottom, endPoint: .top)
    }

    var body: some View {
        ZStack {
            // 1) 게이지 바탕 (거의 검정 — 지도가 비쳐도 숫자가 또렷하게)
            Circle()
                .fill(Color.black.opacity(0.80))

            // 2) 얇은 회색 링
            Circle()
                .stroke(Color.white.opacity(0.16), lineWidth: 1.4)
                .padding(diameter * 0.035)

            // 3) 은은한 눈금
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = size.width / 2 - size.width * 0.035
                let tickCount = 48
                for index in 0..<tickCount {
                    let angle = Double(index) * (360.0 / Double(tickCount)) * .pi / 180.0
                    let isMajor = index % 4 == 0
                    let length: CGFloat = size.width * (isMajor ? 0.020 : 0.012)
                    let dx = CGFloat(cos(angle))
                    let dy = CGFloat(sin(angle))
                    let p1 = CGPoint(x: center.x + dx * (outer - length),
                                     y: center.y + dy * (outer - length))
                    let p2 = CGPoint(x: center.x + dx * (outer - size.width * 0.004),
                                     y: center.y + dy * (outer - size.width * 0.004))
                    var path = Path()
                    path.move(to: p1)
                    path.addLine(to: p2)
                    context.stroke(path,
                                   with: .color(Color.white.opacity(isMajor ? 0.22 : 0.14)),
                                   style: StrokeStyle(lineWidth: 1, lineCap: .round))
                }
            }
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false)

            // 4) REGEN 호 (왼쪽 · 6시에서 시계 방향으로 9시 쪽으로 자람)
            Circle()
                .trim(from: 0.25, to: min(1.0, 0.25 + Self.arcSpan * max(regenRatio, 0.0001)))
                .stroke(regenColor, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                .shadow(color: regenColor.opacity(0.55), radius: 4)
                .opacity(regenRatio > 0.004 ? 1 : 0)
                .padding(diameter * 0.035)
                .animation(.easeOut(duration: 0.18), value: regenRatio)

            // 5) POWER 호 (오른쪽 · 6시에서 반시계 방향으로 3시 쪽으로 자람)
            Circle()
                .trim(from: max(0.0, 0.25 - Self.arcSpan * max(powerRatio, 0.0001)), to: 0.25)
                .stroke(powerGradient, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                .shadow(color: Theme.powerCyan.opacity(0.5), radius: 4)
                .opacity(powerRatio > 0.004 ? 1 : 0)
                .padding(diameter * 0.035)
                .animation(.easeOut(duration: 0.18), value: powerRatio)

            // 6) 속도 숫자
            Text("\(roundedSpeed)")
                .font(.system(size: diameter * 0.35, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .foregroundStyle(overspeed ? Theme.red : Color.white)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.15), value: roundedSpeed)
                .position(x: diameter / 2, y: diameter * 0.455)

            // 7) km/h
            Text("km/h")
                .font(.system(size: diameter * 0.062, weight: .regular, design: .rounded))
                .tracking(0.3)
                .foregroundStyle(Color.white.opacity(0.58))
                .position(x: diameter / 2, y: diameter * 0.64)

            // 8) REGEN · POWER 라벨
            Text("REGEN")
                .font(.system(size: diameter * 0.048, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(regenRatio > 0.004 ? regenColor : Color.white.opacity(0.42))
                .position(x: diameter * 0.215, y: diameter * 0.67)
            Text("POWER")
                .font(.system(size: diameter * 0.048, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(powerRatio > 0.004 ? Theme.powerCyan : Color.white.opacity(0.42))
                .position(x: diameter * 0.79, y: diameter * 0.67)

            // 9) P R N D 기어 캡슐
            GearCapsulePill(gear: gear, height: diameter * 0.125)
                .frame(width: diameter * 0.63)
                .position(x: diameter / 2, y: diameter * 0.825)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var text = "속도 \(roundedSpeed) 킬로미터 매 시, 기어 \(gear.rawValue)"
        if regenRatio > 0.004 {
            text += ", 회생제동 \(Int((regenRatio * 100).rounded()))퍼센트"
        }
        if powerRatio > 0.004 {
            text += ", 출력 \(Int((powerRatio * 100).rounded()))퍼센트"
        }
        return text
    }
}

/// 게이지 아래쪽에 들어가는 컴팩트 P R N D 캡슐. 현재 기어만 파란 알약으로 강조.
struct GearCapsulePill: View {
    let gear: Gear
    let height: CGFloat

    private let gears: [Gear] = [.p, .r, .n, .d]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(gears, id: \.self) { item in
                let isActive = gear == item
                Text(item.rawValue)
                    .font(.system(size: height * 0.46, weight: isActive ? .heavy : .semibold, design: .rounded))
                    .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.42))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if isActive {
                            Capsule()
                                .fill(Theme.gearBlue)
                                .padding(.vertical, height * 0.06)
                                .padding(.horizontal, height * 0.07)
                        }
                    }
            }
        }
        .padding(.horizontal, height * 0.10)
        .frame(height: height)
        .background {
            Capsule().fill(Color.white.opacity(0.055))
        }
        .overlay {
            Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.8)
        }
        .animation(.easeOut(duration: 0.2), value: gear)
        .accessibilityHidden(true)
    }
}

// MARK: - 배터리 알약 (게이지 아래)

struct ClusterBatteryPill: View {
    let batteryPercent: Double?
    let rangeKm: Double?
    let isCharging: Bool
    let minWidth: CGFloat

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: batterySymbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(batteryColor)
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minWidth: minWidth)
        .frame(height: 28)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.black.opacity(0.55))
            }
        }
        .overlay {
            Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.8)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("배터리 \(text)")
    }

    private var text: String {
        guard let batteryPercent else { return "--%" }
        let percentText = "\(Int(batteryPercent.rounded()))%"
        guard let rangeKm, rangeKm > 0 else { return percentText }
        return "\(percentText) · \(Int(rangeKm.rounded())) km"
    }

    private var batterySymbol: String {
        guard let batteryPercent else { return "battery.0" }
        if isCharging { return "bolt.fill" }
        if batteryPercent >= 87 { return "battery.100" }
        if batteryPercent >= 62 { return "battery.75" }
        if batteryPercent >= 37 { return "battery.50" }
        if batteryPercent >= 12 { return "battery.25" }
        return "battery.0"
    }

    private var batteryColor: Color {
        guard let batteryPercent else { return Color.white.opacity(0.35) }
        if isCharging { return Theme.regenGreen }
        if batteryPercent < 15 { return Theme.red }
        return Theme.regenGreen
    }
}

// MARK: - TBT(회전 안내) 카드

struct ClusterTurnCard: View {
    let rgCode: Int
    let distanceM: Int
    let name: String
    let width: CGFloat

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: TurnArrow.symbol(for: rgCode))
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 40, height: 40)
                .contentTransition(.identity)

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(distanceValue)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .contentTransition(.identity)
                    Text(distanceUnit)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                .fixedSize()

                Text(name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .frame(width: width, alignment: .leading)
        .modifier(GlassPanel(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(distanceValue)\(distanceUnit) \(name) \(turnLabel)")
    }

    private var distanceValue: String {
        guard distanceM >= 0 else { return "--" }
        if distanceM >= 1000 {
            return String(format: "%.1f", Double(distanceM) / 1000.0)
        }
        return "\(distanceM)"
    }

    private var distanceUnit: String {
        distanceM >= 1000 ? "km" : "m"
    }

    private var turnLabel: String {
        switch TurnArrow.symbol(for: rgCode) {
        case "arrow.turn.up.left": return "좌회전"
        case "arrow.turn.up.right": return "우회전"
        case "arrow.uturn.down": return "유턴"
        case "arrow.up.left": return "좌측 방향"
        case "arrow.up.right": return "우측 방향"
        default: return "직진"
        }
    }
}

// MARK: - 단속카메라 배지 (실제 길안내 중 안전운전 정보가 있을 때만)

struct ClusterCameraBadge: View {
    let camera: CameraDisplayState
    let overspeed: Bool

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(Color.white)
                Circle().strokeBorder(Color(red: 0.85, green: 0.11, blue: 0.11), lineWidth: 3)
                Text("\(camera.limit)")
                    .font(.system(size: camera.limit >= 100 ? 10 : 13, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.black)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 0) {
                Text(camera.kind.isEmpty ? "단속카메라" : camera.kind)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
                if camera.distanceM >= 0 {
                    Text(distanceText)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(overspeed ? Theme.red : Color.white)
                        .contentTransition(.identity)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.black.opacity(0.55))
            }
        }
        .overlay {
            Capsule().stroke(overspeed ? Theme.red.opacity(0.8) : Color.white.opacity(0.09), lineWidth: 0.8)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(camera.kind) 제한속도 \(camera.limit) 킬로미터 \(distanceText)")
    }

    private var distanceText: String {
        if camera.distanceM >= 1000 {
            return String(format: "%.1fkm", Double(camera.distanceM) / 1000.0)
        }
        return "\(camera.distanceM)m"
    }
}

// MARK: - 오른쪽 위 BLE 알약 + 설정 버튼

struct ClusterTopRightBar: View {
    let status: ConnectionStatus
    let isDemo: Bool
    let isGuiding: Bool
    let onPillTap: () -> Void
    let onGearTap: () -> Void

    private var dotColor: Color {
        if isDemo { return Theme.amber }
        switch status {
        case .connected: return Theme.regenGreen
        case .scanning, .connecting, .pairing, .demo: return Theme.amber
        case .failed: return Theme.red
        case .disconnected: return Color.white.opacity(0.35)
        }
    }

    private var modeLabel: String {
        if isDemo { return "데모" }
        if status == .connected { return "모델 Y" }
        if isGuiding { return "GPS" }
        return "대기"
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onPillTap) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    Text("BLE")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.92))
                    Rectangle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 1, height: 12)
                    Text(modeLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(Color.black.opacity(0.55))
                    }
                }
                .overlay {
                    Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("연결 상태 \(modeLabel)")

            Button(action: onGearTap) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("설정")
        }
    }
}

// MARK: - 하단 차선 안내 알약

struct ClusterLanePill: View {
    let distanceText: String?
    let lanes: [LaneArrowItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let distanceText {
                Text(distanceText)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .contentTransition(.identity)
            }
            HStack(spacing: 18) {
                ForEach(Array(lanes.enumerated()), id: \.offset) { _, lane in
                    Image(systemName: lane.symbol)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(lane.suggested ? Theme.laneCyan : Color.white.opacity(0.42))
                        .frame(width: 24, height: 26)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.black.opacity(0.60))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("차선 안내 \(lanes.count)개 차선")
    }
}

// MARK: - 가상 지도 (데모 모드 / 길안내 대기 배경)

/// 실제 카카오내비 지도 대신 어두운 스타일의 도로·노란 경로선·자차를 그리는 가상 지도.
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

                // 4) 경로선 (카카오내비 주행 경로처럼 노란색)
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

                let routeColor = Color(red: 0.98, green: 0.79, blue: 0.18)
                let alpha: Double = guidanceActive ? 1.0 : 0.32
                context.stroke(
                    route,
                    with: .color(routeColor.opacity(0.24 * alpha)),
                    style: StrokeStyle(lineWidth: max(22, w * 0.060), lineCap: .round, lineJoin: .round)
                )
                context.stroke(
                    route,
                    with: .color(routeColor.opacity(alpha)),
                    style: StrokeStyle(lineWidth: max(11, w * 0.032), lineCap: .round, lineJoin: .round)
                )
                if animated {
                    let flow = (20 + speedKph * 2.4) * t
                    context.stroke(
                        route,
                        with: .color(Color.white.opacity(0.55 * alpha)),
                        style: StrokeStyle(
                            lineWidth: max(2.5, w * 0.008),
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

/// KakaoNaviBridge 가 만든 KNNaviView(전체 화면 카카오내비 지도)를 담는 컨테이너.
/// v3 클러스터에서는 KNNaviView 의 내장 HUD 를 숨기고 지도만 아래에 깔아 둡니다.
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
