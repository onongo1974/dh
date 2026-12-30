import Combine
import Foundation
import SwiftUI
import TeslaBLEKeyKit

enum ConnectionStatus: Equatable {
    case disconnected
    case scanning
    case connecting
    case connected
    case pairing
    case demo
    case failed(String)

    /// Short label shown in the dashboard status badge.
    var label: String {
        switch self {
        case .disconnected: return "연결 끊김"
        case .scanning: return "스캔 중"
        case .connecting: return "연결 중"
        case .connected: return "연결됨"
        case .pairing: return "키 등록 중"
        case .demo: return "데모 모드"
        case .failed: return "연결 끊김"
        }
    }

    var isInflight: Bool {
        switch self {
        case .scanning, .connecting, .pairing: return true
        default: return false
        }
    }
}

/// Owns the BLE connection, the phone key, the polling loop and the demo drive.
@MainActor
final class VehicleController: ObservableObject {
    private enum DefaultsKey {
        static let vin = "vehicleVIN"
        static let demo = "demoMode"
        static let autoConnect = "autoConnect"
    }

    @Published private(set) var snapshot = VehicleSnapshot()
    @Published private(set) var status: ConnectionStatus = .disconnected
    @Published private(set) var isDemoMode: Bool = false
    @Published private(set) var vin: String = ""
    @Published private(set) var hasKey: Bool = false
    @Published private(set) var busy: Bool = false
    @Published private(set) var logLines: [String] = []
    @Published private(set) var lastError: String?
    @Published private(set) var autoConnect: Bool = true
    @Published var pairingPromptVisible: Bool = false

    private let defaults = UserDefaults.standard
    private var privateKey: TeslaPrivateKey?
    private var connection: BLEConnection?
    private var vehicle: TeslaVehicle?
    private var sessionTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?
    private var demo = DemoDriveSimulator()

    init() {
        vin = defaults.string(forKey: DefaultsKey.vin) ?? ""
        if defaults.object(forKey: DefaultsKey.demo) != nil {
            isDemoMode = defaults.bool(forKey: DefaultsKey.demo)
        } else {
            // 처음 설치했고 아직 VIN을 입력하지 않았다면, 카카오 앱 키·차량 없이도
            // 전체 화면 지도 HUD(속도·단속카메라·기어·배터리)를 바로 미리 볼 수 있게 데모 모드로 시작합니다.
            isDemoMode = vin.isEmpty
        }
        if defaults.object(forKey: DefaultsKey.autoConnect) != nil {
            autoConnect = defaults.bool(forKey: DefaultsKey.autoConnect)
        }
        privateKey = KeychainKeyStore.load()
        hasKey = privateKey != nil
    }

    // MARK: - Lifecycle

    func onAppear() {
        if isDemoMode {
            startDemo()
        } else if autoConnect && isVINValid && hasKey && status == .disconnected {
            connect()
        }
    }

    // MARK: - VIN

    var isVINValid: Bool {
        vin.count == 17 && !vin.contains(where: { "IOQ".contains($0) })
    }

    func setVIN(_ value: String) {
        let filtered = value.uppercased().filter { $0.isLetter || $0.isNumber }
        vin = String(filtered.prefix(17))
        defaults.set(vin, forKey: DefaultsKey.vin)
    }

    // MARK: - Settings

    func setAutoConnect(_ on: Bool) {
        autoConnect = on
        defaults.set(on, forKey: DefaultsKey.autoConnect)
    }

    // MARK: - BLE key

    var keyFingerprint: String {
        guard let privateKey else { return "없음" }
        return privateKey.publicKey.prefix(5).map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    func ensureKey() {
        if privateKey == nil {
            let key = KeychainKeyStore.loadOrCreate()
            privateKey = key
            hasKey = true
            appendLog("BLE 키를 새로 만들어 Keychain에 저장했습니다.")
        }
    }

    func resetKey() {
        KeychainKeyStore.delete()
        privateKey = nil
        hasKey = false
        appendLog("BLE 키를 삭제했습니다. 차량 화이트리스트에 남은 키는 차량 화면에서 직접 지워 주세요.")
    }

    // MARK: - Demo mode

    func setDemoMode(_ on: Bool) {
        isDemoMode = on
        defaults.set(on, forKey: DefaultsKey.demo)
        if on {
            teardownSession()
            busy = false
            lastError = nil
            startDemo()
        } else {
            stopDemo()
            snapshot = VehicleSnapshot()
            status = .disconnected
        }
    }

    private func startDemo() {
        stopDemo()
        demo = DemoDriveSimulator()
        status = .demo
        snapshot = demo.tick(dt: 0)
        demoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self = self else { return }
                if Task.isCancelled { return }
                self.snapshot = self.demo.tick(dt: 0.1)
            }
        }
    }

    private func stopDemo() {
        demoTask?.cancel()
        demoTask = nil
    }

    // MARK: - Connection

    func connect() {
        guard !isDemoMode else { return }
        guard isVINValid else {
            lastError = "VIN 17자리를 먼저 입력해 주세요."
            appendLog(lastError ?? "")
            return
        }
        guard !busy else { return }
        ensureKey()
        guard let key = privateKey else { return }

        teardownSession()
        busy = true
        lastError = nil
        status = .connecting
        snapshot = VehicleSnapshot()
        let vinToConnect = vin

        sessionTask = Task { [weak self] in
            guard let self = self else { return }
            await self.runSession(vin: vinToConnect, key: key)
        }
    }

    func disconnect() {
        teardownSession()
        busy = false
        if !isDemoMode {
            status = .disconnected
        }
        appendLog("연결을 해제했습니다.")
    }

    private func runSession(vin: String, key: TeslaPrivateKey) async {
        var conn: BLEConnection?
        do {
            let ble = try BLEConnection(vin: vin)
            conn = ble
            connection = ble
            appendLog("차량 BLE 신호를 찾는 중…")
            status = .scanning

            try await ble.connect(timeout: 25)
            try Task.checkCancellation()

            appendLog("BLE 연결됨. 보안 세션을 시작합니다…")
            status = .connecting

            let veh = try TeslaVehicle(connector: ble, privateKey: key, configuration: .standard)
            try await veh.connect()
            try await veh.startVCSECSession()
            try? await veh.wakeVehicle()
            try await veh.startInfotainmentSession()
            try Task.checkCancellation()

            vehicle = veh
            busy = false
            status = .connected
            appendLog("차량 연결 완료")
            await pollLoop(veh)
        } catch {
            conn?.close()
            if Task.isCancelled {
                return
            }
            busy = false
            let message = friendly(error)
            lastError = message
            status = .failed(message)
            appendLog("연결 실패: \(message)")
            vehicle?.disconnect()
            vehicle = nil
            connection = nil
        }
    }

    private func pollLoop(_ veh: TeslaVehicle) async {
        var consecutiveFailures = 0
        while !Task.isCancelled {
            do {
                let data = try await veh.getVehicleData()
                snapshot = VehicleDataMapper.snapshot(from: data)
                consecutiveFailures = 0
                if status != .connected { status = .connected }
                lastError = nil
            } catch {
                if Task.isCancelled { return }
                consecutiveFailures += 1
                let message = friendly(error)

                if let teslaError = error as? TeslaError {
                    switch teslaError {
                    case .keyNotPaired:
                        appendLog("차량이 이 키를 승인하지 않았습니다. 설정에서 키 등록(addKey)을 진행하세요.")
                        lastError = message
                        status = .failed(message)
                        teardownSession()
                        return
                    case .noSession(_):
                        appendLog("세션이 끊어져 다시 연결합니다…")
                        do {
                            try await veh.startVCSECSession()
                            try await veh.startInfotainmentSession()
                        } catch {
                            appendLog("세션 재연결 실패: \(friendly(error))")
                        }
                    default:
                        break
                    }
                }

                if consecutiveFailures >= 4 {
                    appendLog("차량 응답이 없어 연결을 해제합니다: \(message)")
                    lastError = message
                    status = .failed(message)
                    teardownSession()
                    return
                }
                if consecutiveFailures == 1 {
                    appendLog("데이터 수신 오류: \(message) (재시도)")
                }
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
    }

    private func teardownSession() {
        sessionTask?.cancel()
        sessionTask = nil
        vehicle?.disconnect()
        vehicle = nil
        connection?.close()
        connection = nil
    }

    // MARK: - Pairing (addKey)

    func requestPairing() {
        guard !isDemoMode else {
            lastError = "데모 모드에서는 키 등록을 할 수 없습니다."
            return
        }
        guard isVINValid else {
            lastError = "VIN 17자리를 먼저 입력해 주세요."
            appendLog(lastError ?? "")
            return
        }
        guard !busy else { return }
        ensureKey()
        guard let key = privateKey else { return }

        teardownSession()
        busy = true
        lastError = nil
        pairingPromptVisible = false
        status = .pairing
        let vinToPair = vin

        sessionTask = Task { [weak self] in
            guard let self = self else { return }
            await self.runPairing(vin: vinToPair, key: key)
        }
    }

    private func runPairing(vin: String, key: TeslaPrivateKey) async {
        var conn: BLEConnection?
        do {
            let ble = try BLEConnection(vin: vin)
            conn = ble
            connection = ble
            appendLog("키 등록: 차량 BLE 신호를 찾는 중…")
            status = .scanning

            try await ble.connect(timeout: 25)
            try Task.checkCancellation()

            status = .pairing
            pairingPromptVisible = true
            appendLog("키 등록 요청을 보냅니다. 차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인해 주세요.")

            let pairing = TeslaPairing(connector: ble)
            do {
                try await pairing.requestPairing(
                    publicKey: key.publicKey,
                    role: .driver,
                    formFactor: .iosDevice
                )
                appendLog("키 등록 요청 완료. 차량 화면에서 승인을 확인한 뒤 '차량에 연결'을 눌러 주세요.")
            } catch let error as TeslaError where error == .timeout {
                appendLog("요청을 보냈습니다. 카드키를 대고 차량 화면에서 승인한 뒤 '차량에 연결'을 눌러 확인하세요.")
            }

            busy = false
            status = .disconnected
            ble.close()
            connection = nil
        } catch {
            conn?.close()
            connection = nil
            busy = false
            if Task.isCancelled {
                status = .disconnected
                return
            }
            let message = friendly(error)
            lastError = message
            status = .failed(message)
            appendLog("키 등록 실패: \(message)")
        }
    }

    // MARK: - One-touch controls

    func toggleLock() {
        if isDemoMode {
            demo.toggleLock()
            appendLog(demo.locked ? "(데모) 차량 잠금" : "(데모) 차량 잠금 해제")
            return
        }
        let shouldUnlock = snapshot.locked ?? true
        let name = shouldUnlock ? "잠금 해제" : "잠금"
        run(name) { vehicle in
            if shouldUnlock {
                try await vehicle.unlock()
            } else {
                try await vehicle.lock()
            }
        }
    }

    func toggleTrunk() {
        if isDemoMode {
            demo.toggleTrunk()
            appendLog(demo.trunkOpen ? "(데모) 트렁크 열기" : "(데모) 트렁크 닫기")
            return
        }
        let shouldOpen = !snapshot.trunkOpen
        run(shouldOpen ? "트렁크 열기" : "트렁크 닫기") { vehicle in
            if shouldOpen {
                try await vehicle.openTrunk()
            } else {
                try await vehicle.closeTrunk()
            }
        }
    }

    func openFrunk() {
        if isDemoMode {
            demo.toggleFrunk()
            appendLog(demo.frunkOpen ? "(데모) 프렁크 닫기" : "(데모) 프렁크 열기")
            return
        }
        run("프렁크 열기") { vehicle in
            try await vehicle.openFrunk()
        }
    }

    func toggleClimate() {
        if isDemoMode {
            demo.toggleClimate()
            appendLog(demo.climateOn ? "(데모) 공조 켜기" : "(데모) 공조 끄기")
            return
        }
        let shouldTurnOn = !snapshot.climateOn
        run(shouldTurnOn ? "공조 켜기" : "공조 끄기") { vehicle in
            try await vehicle.setClimateAuto(enabled: shouldTurnOn)
        }
    }

    private func run(_ name: String, action: @escaping (TeslaVehicle) async throws -> Void) {
        guard let vehicle else {
            appendLog("\(name): 차량에 연결되어 있지 않습니다.")
            return
        }
        Task { [weak self] in
            do {
                try await action(vehicle)
                self?.appendLog("\(name) 명령을 보냈습니다.")
            } catch {
                guard let self = self else { return }
                self.appendLog("\(name) 실패: \(self.friendly(error))")
            }
        }
    }

    // MARK: - Logging & error text

    func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logLines.append("[\(formatter.string(from: Date()))] \(message)")
        if logLines.count > 60 {
            logLines.removeFirst(logLines.count - 60)
        }
    }

    private func friendly(_ error: Error) -> String {
        if let te = error as? TeslaError {
            switch te {
            case .bluetoothUnauthorized:
                return "블루투스 권한이 필요합니다."
            case .bluetoothPoweredOff:
                return "블루투스를 켜 주세요."
            case .bluetoothUnavailable, .bluetoothUnsupported:
                return "이 기기에서 블루투스를 사용할 수 없습니다."
            case .invalidVIN:
                return "VIN이 올바르지 않습니다."
            case .scanTimedOut, .vehicleNotFound:
                return "차량을 찾을 수 없습니다. 차량 근처인지, 블루투스가 켜져 있는지 확인하세요."
            case .maxBLEConnectionsExceeded:
                return "차량에 이미 블루투스 기기가 최대 개수만큼 연결되어 있습니다."
            case .notConnected:
                return "차량과 연결이 끊어졌습니다."
            case .keyNotPaired:
                return "차량이 키를 승인하지 않았습니다. 설정에서 키 등록(addKey)을 진행하세요."
            case .vehicleBusy:
                return "차량이 바쁩니다. 잠시 후 다시 시도합니다."
            case .timeout:
                return "차량 응답 시간이 초과됐습니다."
            case .whitelistError(let code):
                return "차량이 키 등록을 거부했습니다 (코드 \(code))."
            default:
                return te.errorDescription ?? error.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
