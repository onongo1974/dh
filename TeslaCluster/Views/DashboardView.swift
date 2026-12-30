import SwiftUI

/// 전체 화면 카카오내비 지도 + 사용자 지정 HUD 레이아웃 (v2).
///
/// - 지도: 화면 전체 (실제: 카카오내비 KNNaviView, 데모: 가상 지도)
/// - 데모·대기: 왼쪽 위에 회색 원형 속도·회생제동 게이지 + 단속카메라 표지(빨간 원형) + 초소형 기어·배터리 알약
/// - 실제 길안내: 카카오내비 TBT 패널·자체 속도/단속 표지·하단 상태바·자차 화살표와 겹치지 않는
///   상단 빈 영역(중앙)에 원형 게이지 + 기어·배터리 알약을 배치(중복 표지·하단 칩은 숨김)
/// - 오른쪽 위: 은은하게 떠 있는 설정(⚙️) · 목적지 검색 · 길안내 시작/종료 버튼
/// - 오른쪽 아래: 차량 원터치 제어(잠금·트렁크·프렁크·공조) 접이식 서랍
struct DashboardView: View {
    @EnvironmentObject private var controller: VehicleController
    @EnvironmentObject private var navi: KakaoNaviManager

    @State private var showSettings = false
    @State private var showSearch = false
    @State private var showControls = false

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let geoOrigin = geo.frame(in: .global).origin
            ZStack {
                mapLayer
                    .ignoresSafeArea()
                hud(isLandscape: isLandscape, size: geo.size, geoOrigin: geoOrigin)
            }
        }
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
                    Text("오른쪽 위 돋보기 버튼으로 목적지를 검색하면\n이 화면 전체가 카카오내비 지도로 바뀝니다.")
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
                    Text("설정에서 카카오 네이티브 앱 키를 입력하면\n이 화면 전체에 전체 화면 길안내 지도가 표시됩니다.\n앱 키 없이도 데모 모드로 HUD 배치를 바로 미리 볼 수 있어요.")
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

    // MARK: - HUD

    /// HUD 요소 배치 계산 결과(최상단 원형 게이지 그룹의 가로 중심·상단 여백, 하단 컨트롤 여백).
    private struct GaugeLayout {
        var centerX: CGFloat = 0
        var top: CGFloat = 6
        var bottomInset: CGFloat = 10
    }

    private func hud(isLandscape: Bool, size: CGSize, geoOrigin: CGPoint) -> some View {
        let realGuiding = isRealGuiding
        let layout = gaugeLayout(size: size, geoOrigin: geoOrigin, isLandscape: isLandscape, realGuiding: realGuiding)
        let sidePadding: CGFloat = isLandscape ? 20 : 14

        return ZStack {
            // 데모·대기: 왼쪽 위 / 실제 길안내: 카카오내비 UI와 겹치지 않는 상단 빈 영역
            VStack(alignment: realGuiding ? .center : .leading, spacing: 6) {
                SpeedHUDView(
                    speedKph: displaySpeed,
                    powerKw: displayPowerKw,
                    camera: cameraDisplay,
                    overspeed: isOverspeed,
                    showsCameraBadge: !realGuiding
                )
                TinyGearBatteryPill(
                    gear: controller.snapshot.gear,
                    batteryPercent: batteryPercentValue,
                    isCharging: controller.snapshot.isCharging,
                    status: controller.status
                )
            }
            .frame(width: realGuiding ? SpeedHUDView.gaugeDiameter : nil, alignment: realGuiding ? .center : .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .offset(
                x: realGuiding ? layout.centerX - SpeedHUDView.gaugeDiameter / 2 : sidePadding,
                y: layout.top
            )

            // 오른쪽 위: 떠 있는 컨트롤
            VStack(spacing: 10) {
                FloatingIconButton(systemName: "magnifyingglass", accessibilityLabel: "목적지 검색") {
                    handleSearchTap()
                }
                FloatingIconButton(systemName: routeButtonIcon, tint: routeButtonTint, accessibilityLabel: routeButtonLabel) {
                    handleRouteTap()
                }
                FloatingIconButton(systemName: "gearshape.fill", accessibilityLabel: "설정 및 페어링") {
                    showSettings = true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, sidePadding)
            .padding(.top, 6)

            // 하단: 데모/대기 목적지 칩(실제 길안내 중에는 카카오내비 하단 바가 대신 표시) + 차량 제어 서랍
            VStack(spacing: 8) {
                if !realGuiding, let chip = routeChipText {
                    RouteSummaryChip(text: chip, isDemo: controller.isDemoMode)
                }
                HStack(alignment: .bottom) {
                    Spacer()
                    controlsDrawer
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.horizontal, sidePadding)
            .padding(.bottom, realGuiding ? layout.bottomInset : 10)
        }
    }

    /// 실제 카카오내비 길안내 중에는 KNNaviView 공개 하위 뷰(curDirView / nextDirView / bottomView)의
    /// 화면 프레임을 피해 원형 게이지를 배치합니다.
    /// - 좌우: 왼쪽의 파란 TBT 패널 + 그 오른쪽의 카카오내비 자체 속도/단속 표지 영역을 피하고,
    ///   오른쪽 위 컨트롤 버튼 열을 피한 가운데
    /// - 위아래: 상단 여백, 하단 상태바와 자차 화살표 위쪽
    private func gaugeLayout(size: CGSize, geoOrigin: CGPoint, isLandscape: Bool, realGuiding: Bool) -> GaugeLayout {
        let diameter = SpeedHUDView.gaugeDiameter
        let topPadding: CGFloat = isLandscape ? 6 : 8
        guard realGuiding else { return GaugeLayout(centerX: 0, top: topPadding, bottomInset: 10) }

        let frames = navi.naviFrames
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - geoOrigin.x, y: rect.minY - geoOrigin.y, width: rect.width, height: rect.height)
        }
        let cur = frames.curDirection.isEmpty ? .zero : local(frames.curDirection)
        let next = frames.nextDirection.isEmpty ? .zero : local(frames.nextDirection)
        let bottom = frames.bottom.isEmpty ? .zero : local(frames.bottom)

        // 오른쪽 위 플로팅 버튼 열(44pt) + 여백
        let rightReserved: CGFloat = 20 + 44 + 12
        // 파란 TBT 패널 오른쪽에 붙는 카카오내비 자체 속도·단속 표지 영역(약 130pt)
        let naviSpeedBadgeReserve: CGFloat = 132

        // 오른쪽 아래 차량 제어 서랍은 카카오내비 하단 상태바 위로 올립니다.
        let bottomEdge = bottom.height > 1 ? bottom.minY : size.height
        let bottomInset: CGFloat
        if bottom.height > 1 {
            bottomInset = max(10, (size.height - bottom.minY) + 8)
        } else {
            bottomInset = isLandscape ? 84 : 10
        }

        // 게이지(110pt) + 기어·배터리 알약(약 24pt)이 하단 상태바 위에 들어와야 합니다.
        let maxTop = max(topPadding, bottomEdge - diameter - 30 - 10)

        if isLandscape {
            let leftBoundary: CGFloat
            if cur.width > 1 && cur.width < size.width * 0.6 {
                leftBoundary = max(cur.maxX, next.maxX) + naviSpeedBadgeReserve
            } else {
                // 프레임을 아직 읽기 전: IMG_7503 실측 기준 왼쪽 약 37%를 카카오내비 UI가 사용
                leftBoundary = size.width * 0.37
            }
            let rightBoundary = size.width - rightReserved
            let minCenter = leftBoundary + diameter / 2
            let maxCenter = max(minCenter, rightBoundary - diameter / 2)
            let center = min(max((leftBoundary + rightBoundary) / 2, minCenter), maxCenter)
            return GaugeLayout(centerX: center, top: min(topPadding, maxTop), bottomInset: bottomInset)
        } else {
            // 세로 모드: 상단 TBT 배너가 화면 대부분의 너비를 차지하면 그 아래, 아니면 오른쪽 열 왼편.
            let rightEdgeCenter = max(diameter / 2, size.width - rightReserved - diameter / 2)
            if cur.width > size.width * 0.5 {
                let top = min(max(topPadding, cur.maxY + naviSpeedBadgeReserve + 4), maxTop)
                return GaugeLayout(centerX: rightEdgeCenter, top: top, bottomInset: bottomInset)
            }
            if next.width > size.width * 0.5 {
                let top = min(max(topPadding, next.maxY + 8), maxTop)
                return GaugeLayout(centerX: rightEdgeCenter, top: top, bottomInset: bottomInset)
            }
            return GaugeLayout(centerX: rightEdgeCenter, top: min(topPadding, maxTop), bottomInset: bottomInset)
        }
    }

    private var controlsDrawer: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if showControls {
                HStack(spacing: 8) {
                    CompactControlButton(
                        title: "잠금",
                        systemImage: lockIcon,
                        isOn: controller.snapshot.locked ?? false,
                        tint: Theme.accent
                    ) {
                        controller.toggleLock()
                    }
                    CompactControlButton(
                        title: "트렁크",
                        systemImage: "car.fill",
                        isOn: controller.snapshot.trunkOpen,
                        tint: Theme.amber
                    ) {
                        controller.toggleTrunk()
                    }
                    CompactControlButton(
                        title: "프렁크",
                        systemImage: "shippingbox.fill",
                        isOn: controller.snapshot.frunkOpen,
                        tint: Theme.amber
                    ) {
                        controller.openFrunk()
                    }
                    CompactControlButton(
                        title: "공조",
                        systemImage: "snowflake",
                        isOn: controller.snapshot.climateOn,
                        tint: Theme.accent
                    ) {
                        controller.toggleClimate()
                    }
                }
                .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
            }
            HStack {
                Spacer()
                FloatingIconButton(
                    systemName: showControls ? "xmark" : "car.fill",
                    tint: showControls ? Theme.accent : Color.white,
                    accessibilityLabel: "차량 제어"
                ) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showControls.toggle()
                    }
                }
            }
        }
    }

    // MARK: - Derived HUD values

    private var displaySpeed: Double {
        if controller.isDemoMode { return controller.snapshot.speedKph }
        if controller.status == .connected { return controller.snapshot.speedKph }
        if navi.sdkState.isGuiding { return navi.gpsSpeedKph }
        return 0
    }

    /// 회생제동 게이지용 출력(kW). 차량 BLE 연결 중에만 실제 값이 있고,
    /// GPS만으로 길안내 중이거나 차량 미연결이면 0(회색 원만 표시)입니다.
    private var displayPowerKw: Double {
        if controller.isDemoMode { return controller.snapshot.powerKw }
        if controller.status == .connected { return controller.snapshot.powerKw }
        return 0
    }

    private var cameraDisplay: CameraDisplayState {
        if controller.isDemoMode {
            return DemoCameraCycle.state(at: controller.snapshot.updatedAt, active: navi.demoGuidanceActive)
        }
        return navi.camera
    }

    private var isOverspeed: Bool {
        guard cameraDisplay.active else { return false }
        let speed = displaySpeed.rounded()
        return Double(speed) > Double(cameraDisplay.limit) + 2 || cameraDisplay.sdkViolation
    }

    private var batteryPercentValue: Double? {
        if controller.isDemoMode || controller.status == .connected {
            return controller.snapshot.batteryPercent
        }
        return nil
    }

    private var isRealGuiding: Bool {
        navi.isGuidanceActive || navi.sdkState.isGuiding
    }

    private var isRouteActive: Bool {
        controller.isDemoMode ? navi.demoGuidanceActive : isRealGuiding
    }

    private var routeButtonIcon: String {
        isRouteActive ? "stop.fill" : "arrow.triangle.turn.up.right.diamond.fill"
    }

    private var routeButtonTint: Color {
        isRouteActive ? Theme.red : Theme.accent
    }

    private var routeButtonLabel: String {
        isRouteActive ? "길안내 종료" : "길안내 시작"
    }

    private var lockIcon: String {
        if let locked = controller.snapshot.locked {
            return locked ? "lock.fill" : "lock.open.fill"
        }
        return "lock.fill"
    }

    private var routeChipText: String? {
        if controller.isDemoMode {
            guard navi.demoGuidanceActive else { return nil }
            return "\(navi.demoDestinationName) · 데모 안내 중"
        }
        guard isRealGuiding else { return nil }
        let name = navi.destinationName ?? "길안내 중"
        var parts: [String] = [name]
        if navi.remainDistanceM > 0 { parts.append(distanceText(navi.remainDistanceM)) }
        if navi.remainTimeS > 0 { parts.append(durationText(navi.remainTimeS)) }
        return parts.joined(separator: " · ")
    }

    private func distanceText(_ meters: Int) -> String {
        if meters >= 1000 { return String(format: "%.1f km", Double(meters) / 1000) }
        return "\(meters) m"
    }

    private func durationText(_ seconds: Int) -> String {
        let minutes = max(1, seconds / 60)
        if minutes >= 60 { return "\(minutes / 60)시간 \(minutes % 60)분" }
        return "\(minutes)분"
    }

    // MARK: - Actions

    private func handleSearchTap() {
        if controller.isDemoMode {
            showSearch = true
        } else if navi.hasStoredKey && navi.sdkState.isReady {
            showSearch = true
        } else {
            showSettings = true
        }
    }

    private func handleRouteTap() {
        if controller.isDemoMode {
            withAnimation(.easeInOut(duration: 0.2)) {
                navi.demoGuidanceActive.toggle()
            }
            return
        }
        if isRealGuiding {
            navi.stopGuidance()
            return
        }
        handleSearchTap()
    }
}
