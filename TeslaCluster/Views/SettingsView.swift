import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var controller: VehicleController
    @Environment(\.dismiss) private var dismiss
    @State private var showResetKeyConfirm = false

    var body: some View {
        NavigationStack {
            List {
                vehicleSection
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
        }
        .preferredColorScheme(.dark)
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
            Text("연결되면 차량과 BLE 보안 세션을 맺고 약 1초 간격으로 주행 데이터를 갱신합니다. 차량 근처에서 블루투스를 켜고 진행하세요.")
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
            Text("차량과 연결되지 않아도 가상 주행 데이터(속도·기어·출력·배터리·공기압)로 계기판을 바로 테스트할 수 있습니다. 하단 제어 버튼도 가상 상태로 동작합니다.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - Log

    private var logSection: some View {
        Section {
            if controller.logLines.isEmpty {
                Text("로그가 없습니다.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textTertiary)
            } else {
                ForEach(Array(controller.logLines.suffix(20).enumerated()), id: \.offset) { item in
                    Text(item.element)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        } header: {
            Text("로그")
        }
        .listRowBackground(Theme.card)
    }
}
