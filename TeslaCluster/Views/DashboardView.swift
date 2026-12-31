import SwiftUI

/// v3.0.0 — 전체 화면 카카오내비 지도 위에 왼쪽 다크 글래스 클러스터를 얹은 계기판.
///
/// - 지도: 화면 전체 (실제: 카카오내비 KNNaviView — 내장 HUD 는 숨기고 지도만, 데모: 가상 지도)
/// - 왼쪽 ~34%: 검정 → 투명 가로 페이드 패널
///   · 왼쪽 위: 시간(오후 2:13) · 외기 18°C · 자동차 아이콘 + 실내 22°
///   · 왼쪽 가운데(80% 컴팩트, 왼쪽 끝에 바짝): 원형 속도계(REGEN/POWER 호 · P R N D 캡슐)
///   · 게이지 아래: 배터리 % · 주행가능거리 알약
/// - 지도 영역 위: TBT 카드(320 m / 영동대로) · (실제 길안내 시) 단속카메라 배지 · 하단 차선 안내 알약
/// - 오른쪽 위: ● BLE 알약 + 설정(⚙️) 버튼
struct DashboardView: View {
    @EnvironmentObject private var controller: VehicleController
    @EnvironmentObject private var navi: KakaoNaviManager

    @State private var showSettings = false
    @State private var showSearch = false

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let fullWidth = geo.size.width + insets.leading + insets.trailing
            let fullHeight = geo.size.height + insets.top + insets.bottom
            let layout = ClusterLayout(size: geo.size, insets: insets, landscape: fullWidth > fullHeight)

            ZStack {
                mapLayer
                    .ignoresSafeArea()

                // 왼쪽 클러스터 페이드 (검정 → 투명 가로 그라디언트)
                LeftClusterFade(width: layout.fadeWidth)
                    .ignoresSafeArea()

                clusterHUD(layout: layout)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(controller)
                .environmentObject(navi)
        }
        .sheet(isPresented: $showSearch) {
            DestinationSearchView()
                .environmentObject(controller)
                .environmentObject(navi)
        }
        .alert("차량에서 키 승인", isPresented: Binding(
            get: { controller.pairingPromptVisible },
            set: { controller.pairingPromptVisible = $0 }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인해 주세요.\n\n승인이 끝나면 설정에서 '차량에 연결'을 눌러 연결을 확인하세요.")
        }
        .alert("카카오내비", isPresented: Binding(
            get: { navi.guidanceError != nil },
            set: { if !$0 { navi.guidanceError = nil } }
        )) {
            Button("확인", role: .cancel) { navi.guidanceError = nil }
        } message: {
            Text(navi.guidanceError ?? "")
        }
        .onAppear {
            if !controller.isDemoMode {
                navi.onAppear()
            }
        }
        .onChange(of: controller.isDemoMode) { _, isDemo in
            if isDemo {
                navi.stopGuidance()
            } else {
                navi.onAppear()
            }
        }
    }

    // MARK: - Map layer (화면 전체)

    @ViewBuilder
    private var mapLayer: some View {
        if controller.isDemoMode {
            DemoMapView(speedKph: controller.snapshot.speedKph, guidanceActive: navi.demoGuidanceActive)
        } else if navi.sdkState == .routing || navi.sdkState == .guiding || navi.isGuidanceActive {
            ZStack {
                // 카카오내비 지도(KNNaviView)가 붙기 전 잠깐의 빈 화면을 막는 배경.
                DemoMapView(speedKph: 0, guidanceActive: false, animated: false)
                KakaoNaviHostView()
            }
        } else {
            ZStack {
                DemoMapView(speedKph: 0, guidanceActive: false, animated: false)
                idleCard
            }
        }
    }

    // MARK: - Idle card (길안내 전 · 키 미설정 안내)

    @ViewBuilder
    private var idleCard: some View {
        VStack(spacing: 12) {
            switch navi.sdkState {
            case .initializing:
                ProgressView()
                    .tint(Theme.accent)
                Text("카카오내비 준비 중…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)

            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Theme.amber)
                Text("카카오내비 초기화 실패")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("설정 열기", systemImage: "gearshape.fill")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Color.black)
                    .controlSize(.small)

                    Button {
                        controller.setDemoMode(true)
                    } label: {
                        Label("데모 미리보기", systemImage: "play.fill")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            default:
                if navi.hasStoredKey {
                    Image(systemName: "map.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("카카오내비 준비됨")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("⚙️ 설정에서 목적지를 검색하면\n이 화면 전체가 카카오내비 지도로 바뀝니다.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        Button {
                            showSearch = true
                        } label: {
                            Label("목적지 검색", systemImage: "magnifyingglass")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .foregroundStyle(Color.black)
                        .controlSize(.small)

                        Button {
                            showSettings = true
                        } label: {
                            Label("설정", systemImage: "gearshape.fill")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    Image(systemName: "map.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("카카오내비 지도")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("설정에서 카카오 네이티브 앱 키를 입력하면\n이 화면 전체에 카카오내비 지도가 표시됩니다.\n앱 키 없이도 데모 모드로 HUD 배치를 바로 미리 볼 수 있어요.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    VStack(spacing: 8) {
                        Button {
                            showSettings = true
                        } label: {
                            Label("앱 키 입력 (설정)", systemImage: "key.fill")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .foregroundStyle(Color.black)
                        .controlSize(.small)

                        Button {
                            controller.setDemoMode(true)
                        } label: {
                            Label("데모 모드로 미리보기", systemImage: "play.fill")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: 320)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.black.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
        )
        .padding(.horizontal, 24)
    }

    // MARK: - Cluster HUD

    @ViewBuilder
    private func clusterHUD(layout L: ClusterLayout) -> some View {
        let snapshot = controller.snapshot
        let demo = controller.isDemoMode
        let connected = controller.status == .connected
        let hasVehicleData = demo || connected

        ZStack {
            // 1) 왼쪽 위 상태 바 (시간 · 외기 · 실내 온도)
            ClusterStatusBar(
                exteriorTempC: hasVehicleData ? snapshot.exteriorTempC : nil,
                interiorTempC: hasVehicleData ? snapshot.interiorTempC : nil
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, L.leadingInset)
            .padding(.top, L.topInset)

            // 2) 원형 속도계 (왼쪽 가운데 · 80% 컴팩트)
            ClusterSpeedGauge(
                speedKph: displaySpeed,
                powerKw: displayPowerKw,
                gear: hasVehicleData ? snapshot.gear : .unknown,
                overspeed: isOverspeed,
                diameter: L.gaugeDiameter
            )
            .position(x: L.gaugeCenter.x, y: L.gaugeCenter.y)

            // 3) 배터리 % · 주행가능거리 알약
            ClusterBatteryPill(
                batteryPercent: batteryPercentValue,
                rangeKm: batteryRangeValue,
                isCharging: snapshot.isCharging,
                minWidth: L.gaugeDiameter * 0.66
            )
            .position(x: L.gaugeCenter.x, y: L.batteryCenterY)

            // 4) TBT 카드 (+ 실제 길안내 중 단속카메라 배지)
            if let tbt = turnByTurn {
                VStack(alignment: .leading, spacing: 8) {
                    ClusterTurnCard(
                        rgCode: tbt.rgCode,
                        distanceM: tbt.distanceM,
                        name: tbt.name,
                        width: L.tbtWidth
                    )
                    if showsCameraBadge {
                        ClusterCameraBadge(camera: cameraDisplay, overspeed: isOverspeed)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, L.tbtLeadingX)
                .padding(.top, L.tbtTopY)
            }

            // 5) 오른쪽 위 BLE 알약 + 설정 버튼
            ClusterTopRightBar(
                status: controller.status,
                isDemo: demo,
                isGuiding: isRealGuiding,
                onPillTap: { showSettings = true },
                onGearTap: { showSettings = true }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, L.trailingInset)
            .padding(.top, L.topInset)

            // 6) 하단 차선 안내 알약
            if let lane = laneGuidance {
                ClusterLanePill(distanceText: lane.distanceText, lanes: lane.lanes)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.leading, L.laneLeadingInset)
                    .padding(.bottom, L.laneBottomInset)
            }
        }
        .frame(width: L.size.width, height: L.size.height)
    }

    // MARK: - Derived HUD values

    private var displaySpeed: Double {
        if controller.isDemoMode { return controller.snapshot.speedKph }
        if controller.status == .connected { return controller.snapshot.speedKph }
        if navi.sdkState.isGuiding { return navi.gpsSpeedKph }
        return 0
    }

    /// POWER/REGEN 호용 출력(kW). 차량 BLE 연결 중에만 실제 값이 있고,
    /// GPS만으로 길안내 중이거나 차량 미연결이면 0(회색 링만 표시)입니다.
    private var displayPowerKw: Double {
        if controller.isDemoMode { return controller.snapshot.powerKw }
        if controller.status == .connected { return controller.snapshot.powerKw }
        return 0
    }

    private var batteryPercentValue: Double? {
        if controller.isDemoMode || controller.status == .connected {
            return controller.snapshot.batteryPercent
        }
        return nil
    }

    private var batteryRangeValue: Double? {
        if controller.isDemoMode || controller.status == .connected {
            return controller.snapshot.rangeKm
        }
        return nil
    }

    private var cameraDisplay: CameraDisplayState { navi.camera }

    private var isOverspeed: Bool {
        guard cameraDisplay.active else { return false }
        let speed = displaySpeed.rounded()
        return Double(speed) > Double(cameraDisplay.limit) + 2 || cameraDisplay.sdkViolation
    }

    private var isRealGuiding: Bool {
        navi.isGuidanceActive || navi.sdkState.isGuiding
    }

    /// 단속카메라 배지는 실제 길안내 중 안전운전 정보가 있을 때만 표시(데모 목업은 카메라 배지 없음).
    private var showsCameraBadge: Bool {
        !controller.isDemoMode && isRealGuiding && cameraDisplay.active
    }

    private struct TurnDisplay {
        let rgCode: Int
        let distanceM: Int
        let name: String
    }

    private var turnByTurn: TurnDisplay? {
        if controller.isDemoMode {
            guard navi.demoGuidanceActive else { return nil }
            return TurnDisplay(rgCode: DemoGuidanceSample.rgCode,
                               distanceM: DemoGuidanceSample.distanceM,
                               name: DemoGuidanceSample.roadName)
        }
        guard isRealGuiding else { return nil }
        let guide = navi.turnGuide
        guard guide.rgCode >= 0 else { return nil }
        var name = guide.displayName
        if name.isEmpty { name = navi.destinationName ?? "길안내" }
        return TurnDisplay(rgCode: guide.rgCode, distanceM: guide.distanceM, name: name)
    }

    private struct LaneDisplay {
        let distanceText: String?
        let lanes: [LaneArrowItem]
    }

    private var laneGuidance: LaneDisplay? {
        if controller.isDemoMode {
            guard navi.demoGuidanceActive else { return nil }
            return LaneDisplay(distanceText: "\(DemoGuidanceSample.laneDistanceM)m",
                               lanes: DemoGuidanceSample.lanes)
        }
        guard isRealGuiding else { return nil }
        let guide = navi.turnGuide
        let items: [LaneArrowItem] = guide.lanes.map { lane in
            LaneArrowItem(symbol: LaneArrowSymbol.symbol(forTurnType: lane.turnType),
                          suggested: lane.isSuggested)
        }
        guard !items.isEmpty else { return nil }
        let distText = guide.laneDistanceM >= 0 ? shortDistanceText(guide.laneDistanceM) : nil
        return LaneDisplay(distanceText: distText, lanes: items)
    }

    private func shortDistanceText(_ meters: Int) -> String {
        if meters >= 1000 { return String(format: "%.1fkm", Double(meters) / 1000.0) }
        return "\(meters)m"
    }
}

// MARK: - v3 클러스터 레이아웃 계산

/// 목업 비율을 세이프 에어리어 좌표에 맞춰 계산합니다.
struct ClusterLayout {
    let size: CGSize
    let insets: EdgeInsets
    let landscape: Bool

    var physicalWidth: CGFloat { size.width + insets.leading + insets.trailing }
    var physicalHeight: CGFloat { size.height + insets.top + insets.bottom }

    /// 왼쪽 검정 → 투명 페이드 폭. 가로: 화면 폭의 34%, 세로: 60%.
    var fadeWidth: CGFloat { physicalWidth * (landscape ? 0.34 : 0.60) }

    var leadingInset: CGFloat { landscape ? 18 : 14 }
    var trailingInset: CGFloat { landscape ? 16 : 12 }
    var topInset: CGFloat { landscape ? 8 : 10 }
    var laneBottomInset: CGFloat { landscape ? 12 : 16 }

    /// 컴팩트 원형 게이지 지름 (화면 높이의 약 52% — 목업 비율의 80% 축소 스케일).
    var gaugeDiameter: CGFloat {
        if landscape {
            return min(max(size.height * 0.52, 168), 250)
        }
        return min(max(size.width * 0.50, 150), 230)
    }

    /// 게이지 중심: 왼쪽 끝(안전 영역)에 18pt 만 띄우고 세로 가운데.
    var gaugeCenter: CGPoint {
        CGPoint(x: leadingInset + gaugeDiameter / 2,
                y: landscape ? size.height * 0.50 : size.height * 0.40)
    }

    var batteryCenterY: CGFloat {
        gaugeCenter.y + gaugeDiameter / 2 + (landscape ? size.height * 0.115 : 42)
    }

    /// 물리 화면 왼쪽 끝 기준 좌표 → 세이프 에어리어 좌표.
    var mapLeftEdge: CGFloat { fadeWidth - insets.leading }

    var tbtLeadingX: CGFloat {
        if landscape {
            return max(mapLeftEdge + 16, leadingInset)
        }
        return max((size.width - tbtWidth) / 2, leadingInset)
    }

    var tbtTopY: CGFloat {
        landscape ? size.height * 0.115 : topInset + 46
    }

    var tbtWidth: CGFloat {
        if landscape {
            let available = size.width - tbtLeadingX - trailingInset
            let preferred = physicalWidth * 0.28
            return min(max(210, preferred), max(210, available))
        }
        return min(300, size.width - 2 * leadingInset)
    }

    var laneLeadingInset: CGFloat {
        landscape ? mapLeftEdge : 0
    }
}
