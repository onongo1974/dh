import SwiftUI
import UIKit

struct SettingsView: View {
    var focusPairing: Bool = false
    @EnvironmentObject private var controller: VehicleController
    @EnvironmentObject private var navi: KakaoNaviManager
    @StateObject private var logStore = AppLogStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showResetKeyConfirm = false
    @State private var showDestinationSearch = false
    @State private var kakaoKeyInput = ""
    @State private var showKakaoKey = false
    @State private var hudMode: String = UserDefaults.standard.string(forKey: ClusterDisplayPrefs.hudModeKey) ?? "off"
    @State private var logCopied = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    vehicleSection
                    navigationSection
                    displaySection
                    controlSection
                    kakaoSection
                    connectionSection
                    keySection
                    demoSection
                    logSection
                }
                .scrollContentBackground(.hidden)
                .background(Theme.background.ignoresSafeArea())
                .tint(Theme.accent)
                .navigationTitle("설정 및 페어링")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("완료") { dismiss() }
                    }
                }
                .confirmationDialog("BLE 키를 삭제할까요?", isPresented: $showResetKeyConfirm, titleVisibility: .visible) {
                    Button("키 삭제", role: .destructive) {
                        controller.resetKey()
                    }
                    Button("취소", role: .cancel) {}
                } message: {
                    Text("이 기기에 저장된 키만 삭제됩니다. 차량 화이트리스트에 남은 키는 차량 화면에서 지워 주세요.")
                }
                .onAppear {
                    guard focusPairing else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        withAnimation { proxy.scrollTo("bleKeySection", anchor: .top) }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showDestinationSearch) {
            DestinationSearchView()
                .environmentObject(controller)
                .environmentObject(navi)
        }
    }

    // MARK: - 길안내 (목적지 검색 · 종료)

    private var navigationSection: some View {
        Section {
            Button {
                showDestinationSearch = true
            } label: {
                Label("목적지 검색 · 길안내 시작", systemImage: "magnifyingglass")
            }

            if navi.isGuidanceActive || navi.sdkState.isGuiding {
                Button(role: .destructive) {
                    navi.stopGuidance()
                } label: {
                    Label("길안내 종료", systemImage: "stop.fill")
                }
            }
        } header: {
            Text("길안내")
        } footer: {
            Text("목적지를 검색하면 계기판 화면이 카카오내비 지도로 바뀌고, 왼쪽 클러스터의 TBT 카드·하단 차선 안내가 실제 길안내 정보로 표시됩니다.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - 화면 · HUD 모드

    private var displaySection: some View {
        Section {
            Picker("HUD 모드", selection: Binding(
                get: { hudMode },
                set: { newValue in
                    hudMode = newValue
                    UserDefaults.standard.set(newValue, forKey: ClusterDisplayPrefs.hudModeKey)
                }
            )) {
                Text("꺼짐").tag("off")
                Text("상하 반전").tag("flip-y")
                Text("좌우 반전").tag("flip-x")
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Button {
                    OrientationController.request(portrait: true)
                } label: {
                    Label("세로 (검색)", systemImage: "iphone.portrait")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    OrientationController.request(portrait: false)
                } label: {
                    Label("가로 (주행)", systemImage: "iphone.landscape")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        } header: {
            Text("화면 · HUD 모드")
        } footer: {
            Text("HUD 모드는 앞유리 반사용 반전 화면입니다. 화면 방향 버튼으로 세로 검색 화면과 가로 주행 계기판을 전환할 수 있고, 기기를 실제로 돌려도 자동으로 바뀝니다.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - 차량 원터치 제어 (v3 클러스터 화면에서 설정 안으로 이동)

    private var controlSection: some View {
        Section {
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
            .frame(maxWidth: .infinity)
        } header: {
            Text("차량 원터치 제어")
        } footer: {
            Text("설정이 열려 있을 때만 동작합니다. (데모 모드에서는 가상 상태로 동작)")
        }
        .listRowBackground(Theme.card)
    }

    private var lockIcon: String {
        if let locked = controller.snapshot.locked {
            return locked ? "lock.fill" : "lock.open.fill"
        }
        return "lock.fill"
    }

    // MARK: - Vehicle

    private var vehicleSection: some View {
        Section {
            TextField("VIN 17자리", text: Binding(
                get: { controller.vin },
                set: { controller.setVIN($0) }
            ))
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.system(.body, design: .monospaced))

            HStack {
                Text("VIN 상태")
                Spacer()
                Text(vinStatusText)
                    .foregroundStyle(controller.isVINValid ? Theme.green : Theme.amber)
            }
            .font(.subheadline)
        } header: {
            Text("차량")
        } footer: {
            Text("VIN은 이 기기에만 저장되고 외부로 전송되지 않습니다. 차량 화면(소프트웨어 메뉴)이나 차량등록증에서 확인할 수 있습니다.")
        }
        .listRowBackground(Theme.card)
    }

    private var vinStatusText: String {
        if controller.vin.isEmpty { return "입력 전" }
        if controller.isVINValid { return "유효 (17자리)" }
        return "\(controller.vin.count)/17자리"
    }

    // MARK: - KakaoNavi (지도·길안내)

    private var kakaoSection: some View {
        Section {
            HStack {
                Text("상태")
                Spacer()
                Text(kakaoStateText)
                    .foregroundStyle(kakaoStateColor)
                    .multilineTextAlignment(.trailing)
            }
            .font(.subheadline)

            if navi.hasStoredKey {
                HStack {
                    Text("저장된 키")
                    Spacer()
                    Text("이 기기에 저장됨 · Keychain")
                        .foregroundStyle(Theme.green)
                }
                .font(.subheadline)
            }

            HStack(spacing: 8) {
                Group {
                    if showKakaoKey {
                        TextField("카카오 네이티브 앱 키", text: $kakaoKeyInput, prompt: Text("여기에 네이티브 앱 키 붙여넣기").foregroundStyle(Theme.textTertiary))
                    } else {
                        SecureField("카카오 네이티브 앱 키", text: $kakaoKeyInput, prompt: Text("여기에 네이티브 앱 키 붙여넣기").foregroundStyle(Theme.textTertiary))
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.accent)

                Button {
                    showKakaoKey.toggle()
                } label: {
                    Image(systemName: showKakaoKey ? "eye.slash" : "eye")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showKakaoKey ? "키 숨기기" : "키 표시")
            }

            if !kakaoKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label(saveHintText, systemImage: "arrow.down.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.amber)
            }

            Button {
                navi.saveAppKey(kakaoKeyInput)
                kakaoKeyInput = ""
                showKakaoKey = false
            } label: {
                Label(navi.hasStoredKey ? "키 저장 후 다시 초기화" : "키 저장 및 SDK 초기화", systemImage: "key.fill")
            }
            .disabled(kakaoKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if navi.hasStoredKey {
                Button(role: .destructive) {
                    navi.removeAppKey()
                } label: {
                    Label("카카오 앱 키 삭제", systemImage: "trash")
                }
            }
        } header: {
            Text("카카오내비 (지도·길안내)")
        } footer: {
            Text("카카오디벨로퍼스 → 내 애플리케이션 → 플랫폼 키에서 '네이티브 앱 키'를 복사해 붙여넣으세요. (iOS) 번들 ID에 com.onongo1974.teslacluster 를 등록해야 합니다. 키는 이 기기의 Keychain에만 저장되고 공개 저장소나 앱 코드에는 들어가지 않습니다.")
        }
        .listRowBackground(Theme.card)
    }

    private var saveHintText: String {
        navi.hasStoredKey
            ? "아래 '키 저장 후 다시 초기화' 버튼을 눌러 저장하세요"
            : "아래 '키 저장 및 SDK 초기화' 버튼을 눌러 저장하세요"
    }

    private var kakaoStateText: String {
        switch navi.sdkState {
        case .notConfigured:
            return "앱 키 없음"
        case .initializing:
            return "인증 중…"
        case .ready:
            return navi.sdkVersion.isEmpty ? "준비됨" : "준비됨 · KNSDK \(navi.sdkVersion)"
        case .routing:
            return "경로 검색 중…"
        case .guiding:
            return "길안내 중"
        case .failed(let message):
            return "실패: \(message)"
        }
    }

    private var kakaoStateColor: Color {
        switch navi.sdkState {
        case .notConfigured: return Theme.amber
        case .initializing, .routing: return Theme.amber
        case .ready, .guiding: return Theme.green
        case .failed: return Theme.red
        }
    }

    // MARK: - Connection

    private var connectionSection: some View {
        Section {
            Button {
                controller.connect()
            } label: {
                Label("차량에 연결", systemImage: "link")
            }
            .disabled(controller.isDemoMode || !controller.isVINValid || controller.busy)

            Button(role: .destructive) {
                controller.disconnect()
            } label: {
                Label("연결 해제", systemImage: "xmark.circle")
            }
            .disabled(controller.status == .disconnected || controller.isDemoMode)

            Toggle("앱 열면 자동 연결", isOn: Binding(
                get: { controller.autoConnect },
                set: { controller.setAutoConnect($0) }
            ))

            if controller.busy || controller.status.isInflight {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(controller.status.label)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if let error = controller.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
            }
        } header: {
            Text("연결")
        } footer: {
            Text("연결되면 차량과 BLE 보안 세션을 맺고 주행(DRIVE) 데이터는 약 1초, 배터리·공조·도어·공기압은 10~15초 간격으로 나누어 읽습니다. 순수 읽기 전용으로 연결하며 차량에 깨우기 신호를 보내지 않습니다. 차량 근처에서 블루투스를 켜고 진행하세요.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - BLE key & pairing

    private var keySection: some View {
        Section {
            HStack {
                Text("키 상태")
                Spacer()
                Text(controller.hasKey ? "생성됨 · Keychain" : "없음")
                    .foregroundStyle(controller.hasKey ? Theme.green : Theme.amber)
            }
            .font(.subheadline)
            .id("bleKeySection")

            HStack {
                Text("공개키 지문")
                Spacer()
                Text(controller.keyFingerprint)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
            }
            .font(.subheadline)

            if !controller.hasKey {
                Button {
                    controller.ensureKey()
                } label: {
                    Label("BLE 키 생성", systemImage: "key.fill")
                }
            }

            Button {
                controller.requestPairing()
            } label: {
                Label("차량에 키 등록 (addKey)", systemImage: "key.fill")
            }
            .disabled(controller.isDemoMode || !controller.isVINValid || controller.busy)

            Button(role: .destructive) {
                showResetKeyConfirm = true
            } label: {
                Label("이 기기의 키 삭제", systemImage: "trash")
            }
            .disabled(!controller.hasKey)
        } header: {
            Text("BLE 키")
        } footer: {
            Text("① VIN 입력 → ② '차량에 키 등록' → ③ 차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인 → ④ '차량에 연결'. 차량 근처에서 블루투스를 켜고, 차량이 깨어 있는 상태로 진행하세요.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - Demo mode

    private var demoSection: some View {
        Section {
            Toggle("데모 모드", isOn: Binding(
                get: { controller.isDemoMode },
                set: { controller.setDemoMode($0) }
            ))
        } header: {
            Text("데모 모드")
        } footer: {
            Text("차량·카카오 앱 키 없이도 데모 모드에서 전체 화면 지도(가상)·현재 속도·단속카메라 제한속도·초소형 기어/배터리 HUD 를 바로 미리 볼 수 있습니다. 속도·기어·배터리는 가상 주행 데이터로 움직이고, 차량 제어 버튼도 가상 상태로 동작합니다.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - Log

    private var logSection: some View {
        Section {
            Button {
                copyLogs()
            } label: {
                Label(logCopied ? "로그 복사됨 ✓" : "로그 복사 (최근 \(logStore.entries.count)줄)", systemImage: "doc.on.doc")
            }
            .disabled(logStore.entries.isEmpty)

            if combinedLogs.isEmpty {
                Text("로그가 없습니다.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textTertiary)
            } else {
                ForEach(Array(combinedLogs.enumerated()), id: \.offset) { item in
                    Text(item.element)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("로그")
        } footer: {
            Text("로그 복사 버튼을 누르면 차량·카카오 로그 전체가 시간순으로 클립보드에 복사됩니다. 화면에는 최신 20줄만 표시됩니다.")
        }
        .listRowBackground(Theme.card)
    }

    private func copyLogs() {
        UIPasteboard.general.string = logStore.lines.joined(separator: "\n")
        logCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            logCopied = false
        }
    }

    /// 차량(BLE)·카카오 로그를 하나로 합친 시간순(오래된 → 최신) 최신 20줄.
    private var combinedLogs: [String] {
        logStore.recentLines
    }
}
