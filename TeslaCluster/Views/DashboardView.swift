import SwiftUI
import UIKit

/// v4.0.0 MyNv — 하이브리드 계기판
///
/// - 화면 전체는 앱 번들의 `cluster.html`(MyNv 웹 클러스터)을 띄운 투명 `WKWebView`.
///   · 가로(주행): BLE 속도계·단속 표지판·전비·재생 음악·공기압 경고·배터리/주행거리·TBT·차선
///   · 세로(검색): 목적지 검색(실제 카카오/Apple 지도 검색) → 5개 경로 시트 → `↱` 로 가로 전환·안내 시작
/// - 그 뒤에는 실제 카카오내비 지도(`KNNaviView`, `KakaoNaviHostView`)가 깔립니다.
///   (데모 모드·길안내 전에는 cluster.html 내장 목업 지도를 보여 줍니다.)
/// - Swift ↔ JS 브리지(`ClusterWebBridge`)가 BLE 텔레메트리·카카오내비 TBT/차선/단속카메라·음악을
///   실시간으로 전달하고, 웹의 버튼(설정·검색·경로 시작·종료·차량 제어·방향 전환)을 네이티브로 연결합니다.
struct DashboardView: View {
    @EnvironmentObject private var controller: VehicleController
    @EnvironmentObject private var navi: KakaoNaviManager
    @StateObject private var webBridge = ClusterWebBridge()

    @State private var showSettings = false
    @State private var settingsFocusPairing = false

    var body: some View {
        ZStack {
            nativeMapLayer
                .ignoresSafeArea()

            // build-20: 세로 경로 선택 화면 위쪽에 실제 지도(MKMapView, 다크)를 띄웁니다.
            // 투명 WKWebView 아래에 깔리고, 지도 영역 터치(핀치·드래그)는 ClusterPassthroughWebView.hitTest
            // 가 이 MKMapView 로 통과시킵니다. (KNSDK 실제 경로 좌표만 그림 · 가짜 SVG 곡선 없음)
            RoutePreviewMapView(model: webBridge.routeMap)
                .ignoresSafeArea()

            ClusterWebView(bridge: webBridge)
                .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        // 가로(주행) 모드는 시스템 테마와 무관하게 항상 다크 고정 (Info.plist UIUserInterfaceStyle=Dark 포함)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .sheet(isPresented: $showSettings) {
            SettingsView(focusPairing: settingsFocusPairing)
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
            webBridge.configure(controller: controller, navi: navi) { focusPairing in
                settingsFocusPairing = focusPairing
                showSettings = true
            }
            UIApplication.shared.isIdleTimerDisabled = true
            controller.onAppear()
            if !controller.isDemoMode {
                navi.onAppear()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: controller.isDemoMode) { _, isDemo in
            if isDemo {
                navi.stopGuidance()
            } else {
                navi.onAppear()
            }
        }
        .onOpenURL { url in
            webBridge.handleDeepLink(url)
        }
    }

    // MARK: - 네이티브 지도 레이어 (실제 카카오내비 KNNaviView)

    @ViewBuilder
    private var nativeMapLayer: some View {
        if !controller.isDemoMode,
           navi.sdkState == .routing || navi.sdkState == .guiding || navi.isGuidanceActive {
            ZStack {
                // KNNaviView 가 붙기 전 잠깐의 빈 화면을 막는 배경.
                Color.black
                KakaoNaviHostView()
                    .environmentObject(navi)
            }
        } else {
            Color.black
        }
    }
}
