import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var controller: VehicleController
    @State private var showSettings = false

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: isLandscape ? 8 : 12) {
                    topBar
                    if isLandscape {
                        HStack(alignment: .center, spacing: 18) {
                            SpeedCluster(snapshot: controller.snapshot)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            ScrollView(showsIndicators: false) {
                                infoColumn
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 12) {
                                SpeedCluster(snapshot: controller.snapshot)
                                    .padding(.top, 2)
                                infoColumn
                            }
                        }
                    }
                    controlBar
                }
                .padding(.horizontal, isLandscape ? 24 : 16)
                .padding(.vertical, 8)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(controller)
        }
        .alert("차량에서 키 승인", isPresented: Binding(
            get: { controller.pairingPromptVisible },
            set: { controller.pairingPromptVisible = $0 }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인해 주세요.\n\n승인이 끝나면 설정에서 '차량에 연결'을 눌러 연결을 확인하세요.")
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            StatusBadge(status: controller.status)
            if controller.isDemoMode {
                Text("가상 주행 데이터")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            if !controller.isDemoMode && controller.status != .connected && !controller.busy {
                Button {
                    controller.connect()
                } label: {
                    Label("연결", systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(Color.black)
                .controlSize(.small)
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.card))
                    .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
            }
            .accessibilityLabel("설정 및 페어링")
        }
    }

    // MARK: - Info cards

    private var infoColumn: some View {
        VStack(spacing: 12) {
            BatteryCard(snapshot: controller.snapshot)
            TireCard(snapshot: controller.snapshot)
            ClosureCard(snapshot: controller.snapshot)
        }
    }

    // MARK: - Bottom control bar

    private var controlBar: some View {
        HStack(spacing: 10) {
            ControlButton(
                title: "잠금/해제",
                systemImage: lockIcon,
                isOn: controller.snapshot.locked ?? false,
                tint: Theme.accent
            ) {
                controller.toggleLock()
            }
            ControlButton(
                title: "트렁크",
                systemImage: "car.fill",
                isOn: controller.snapshot.trunkOpen,
                tint: Theme.amber
            ) {
                controller.toggleTrunk()
            }
            ControlButton(
                title: "프렁크",
                systemImage: "shippingbox.fill",
                isOn: controller.snapshot.frunkOpen,
                tint: Theme.amber
            ) {
                controller.openFrunk()
            }
            ControlButton(
                title: "공조",
                systemImage: "snowflake",
                isOn: controller.snapshot.climateOn,
                tint: Theme.accent
            ) {
                controller.toggleClimate()
            }
        }
    }

    private var lockIcon: String {
        if let locked = controller.snapshot.locked {
            return locked ? "lock.fill" : "lock.open.fill"
        }
        return "lock.fill"
    }
}

// MARK: - Speed cluster

struct SpeedCluster: View {
    let snapshot: VehicleSnapshot

    var body: some View {
        VStack(spacing: 4) {
            Text(String(format: "%.0f", snapshot.speedKph))
                .font(.system(size: 148, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.4)
                .lineLimit(1)
                .foregroundStyle(Theme.textPrimary)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.15), value: Int(snapshot.speedKph.rounded()))
                .accessibilityLabel("속도 \(Int(snapshot.speedKph.rounded())) 킬로미터 매 시")

            Text("km/h")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .tracking(2)

            gearRow
                .padding(.top, 6)

            PowerGauge(powerKw: snapshot.powerKw)
                .frame(maxWidth: 440)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    private var gearRow: some View {
        HStack(spacing: 10) {
            ForEach([Gear.p, .r, .n, .d], id: \.self) { gear in
                Text(gear.rawValue)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(snapshot.gear == gear ? Theme.accent : Theme.textTertiary)
                    .frame(width: 38, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(snapshot.gear == gear ? Theme.accent.opacity(0.16) : Color.clear)
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("기어 \(snapshot.gear.rawValue)")
    }
}

// MARK: - Power / regeneration gauge

struct PowerGauge: View {
    let powerKw: Double
    private let maxKw = 200.0

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let width = geo.size.width
                let half = width / 2
                let clamped = max(-maxKw, min(maxKw, powerKw))
                let length: CGFloat = CGFloat(abs(clamped) / maxKw) * (half - 3)
                let barLength = max(length, 3)
                ZStack {
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .frame(height: 10)
                    Rectangle()
                        .fill(Color.white.opacity(0.30))
                        .frame(width: 2, height: 18)
                    if length > 1 {
                        Capsule()
                            .fill(clamped >= 0 ? Theme.accent : Theme.green)
                            .frame(width: barLength, height: 10)
                            .offset(x: clamped >= 0 ? barLength / 2 : -barLength / 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 18)

            HStack {
                Text(regenText)
                    .foregroundStyle(powerKw < -0.5 ? Theme.green : Theme.textTertiary)
                Spacer()
                Text(powerText)
                    .foregroundStyle(powerKw > 0.5 ? Theme.accent : Theme.textTertiary)
            }
            .font(.caption.weight(.semibold))
            .monospacedDigit()
        }
    }

    private var powerText: String {
        powerKw > 0.5 ? "출력 \(Int(powerKw.rounded())) kW" : "출력"
    }

    private var regenText: String {
        powerKw < -0.5 ? "회생제동 \(Int(abs(powerKw).rounded())) kW" : "회생제동"
    }
}

// MARK: - Info cards

struct BatteryCard: View {
    let snapshot: VehicleSnapshot

    var body: some View {
        Card(title: "배터리", systemImage: "bolt.fill") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(Int(snapshot.batteryPercent.rounded()))%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(snapshot.batteryPercent < 15 ? Theme.red : Theme.textPrimary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.0f km", snapshot.rangeKm))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    Text(snapshot.isCharging ? "충전 중" : "주행가능거리")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(snapshot.isCharging ? Theme.green : Theme.textTertiary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * CGFloat(min(max(snapshot.batteryPercent, 0), 100)) / 100))
                }
            }
            .frame(height: 8)
        }
    }

    private var barColor: Color {
        if snapshot.batteryPercent < 15 { return Theme.red }
        if snapshot.isCharging { return Theme.green }
        return Theme.accent
    }
}

struct TireCard: View {
    let snapshot: VehicleSnapshot

    var body: some View {
        Card(title: "타이어 공기압 · PSI", systemImage: "car.fill") {
            HStack(spacing: 6) {
                TireTile(title: "앞 왼쪽", psi: snapshot.tiresPSI.frontLeft)
                TireTile(title: "앞 오른쪽", psi: snapshot.tiresPSI.frontRight)
                TireTile(title: "뒤 왼쪽", psi: snapshot.tiresPSI.rearLeft)
                TireTile(title: "뒤 오른쪽", psi: snapshot.tiresPSI.rearRight)
            }
        }
    }
}

struct ClosureCard: View {
    let snapshot: VehicleSnapshot

    var body: some View {
        Card(title: "문 · 트렁크 · 충전구", systemImage: "door.left.hand.open") {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    ClosureChip(title: "운전석", isOpen: snapshot.doorDriverFront)
                    ClosureChip(title: "동승석", isOpen: snapshot.doorPassengerFront)
                }
                HStack(spacing: 6) {
                    ClosureChip(title: "뒤 왼쪽", isOpen: snapshot.doorDriverRear)
                    ClosureChip(title: "뒤 오른쪽", isOpen: snapshot.doorPassengerRear)
                }
                HStack(spacing: 6) {
                    ClosureChip(title: "트렁크", isOpen: snapshot.trunkOpen)
                    ClosureChip(title: "프렁크", isOpen: snapshot.frunkOpen)
                    ClosureChip(title: "충전구", isOpen: snapshot.chargePortOpen)
                }
            }
        }
    }
}
