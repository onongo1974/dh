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

    /// Vehicle states are requested ONE category per BLE message.
    ///
    /// build-12 called `getVehicleData()`, which packs 12 categories into one
    /// `GetVehicleData`. On a real car the combined response exceeds the BLE
    /// response MTU and the vehicle rejects it (fault 25
    /// RESPONSE_MTU_EXCEEDED), or the large frame trips the BLE framer, so the
    /// caller only saw a 10s timeout. Reading DRIVE every second and the other
    /// categories every 10–15s keeps each response small and avoids BLE
    /// congestion. See `Vendor/TeslaBLEKeyKit/PATCHES.md`.
    private enum PollCategory: String, CaseIterable {
        case drive
        case charge
        case climate
        case closures
        case tirePressure

        var title: String {
            switch self {
            case .drive: return "DRIVE"
            case .charge: return "CHARGE"
            case .climate: return "CLIMATE"
            case .closures: return "CLOSURES"
            case .tirePressure: return "TIRE"
            }
        }

        /// DRIVE is fetched on every 1s tick; the rest are low-frequency.
        var interval: TimeInterval {
            switch self {
            case .drive: return 1
            case .charge: return 10
            case .climate: return 15
            case .closures: return 15
            case .tirePressure: return 15
            }
        }
    }

    @Published private(set) var snapshot = VehicleSnapshot()
    @Published private(set) var status: ConnectionStatus = .disconnected
    @Published private(set) var isDemoMode: Bool = false
    @Published private(set) var vin: String = ""
    @Published private(set) var hasKey: Bool = false
    @Published private(set) var busy: Bool = false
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
    /// Snapshot accumulated from partial (single-category) responses so a
    /// DRIVE-only reply never wipes battery/climate/closure values.
    private var accumulated = VehicleSnapshot()
    private var logObserver: NSObjectProtocol?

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

        // Forward TeslaBLEKeyKit logs (errors and session progress) into the
        // in-app log so the next real-device test shows what BLE actually got.
        logObserver = NotificationCenter.default.addObserver(
            forName: .teslaBLEKeyLog,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let level = note.userInfo?["level"] as? Int ?? 0
            let raw = note.userInfo?["message"] as? String ?? ""
            Task { @MainActor [weak self] in
                self?.ingestLibraryLog(level: level, raw: raw)
            }
        }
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
        accumulated = VehicleSnapshot()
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
        var currentStep = "BLE 연결"
        let sessionStart = Date()
        do {
            let ble = try BLEConnection(vin: vin)
            conn = ble
            connection = ble
            appendLog("차량 BLE 신호를 찾는 중…")
            status = .scanning

            try await ble.connect(timeout: 25)
            try Task.checkCancellation()

            appendLog("BLE 연결됨 (\(elapsedMs(sessionStart))ms). 보안 세션을 시작합니다…")
            status = .connecting

            var configuration = TeslaVehicleConfiguration.standard
            configuration.commandTimeout = 10
            configuration.sessionTimeout = 15
            let veh = try TeslaVehicle(connector: ble, privateKey: key, configuration: configuration)
            try await veh.connect()

            currentStep = "VCSEC 세션"
            var stepStart = Date()
            appendLog("VCSEC 세션 시작…")
            try await veh.startVCSECSession()
            appendLog("VCSEC 세션 성공 (\(elapsedMs(stepStart))ms)")
            try Task.checkCancellation()

            currentStep = "인포테인먼트 세션"
            stepStart = Date()
            appendLog("인포테인먼트 세션 시작…")
            try await veh.startInfotainmentSession()
            appendLog("인포테인먼트 세션 성공 (\(elapsedMs(stepStart))ms)")
            try Task.checkCancellation()

            // 차량에 어떤 신호도 보내지 않는다 — 깨우기(wakeVehicle) 호출 제거.
            // (2026-12-31 '차 신호 허락 규칙': 순수 읽기 전용 연결만 수행)

            vehicle = veh
            busy = false
            status = .connected
            accumulated = VehicleSnapshot()
            appendLog("차량 연결 완료 (읽기 전용 · 전체 \(elapsedMs(sessionStart))ms)")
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
            appendLog("연결 실패 (\(currentStep), \(elapsedMs(sessionStart))ms): \(message)")
            vehicle?.disconnect()
            vehicle = nil
            connection = nil
        }
    }

    // MARK: - Polling (single-category reads)

    private func pollLoop(_ veh: TeslaVehicle) async {
        var consecutiveFailures = 0
        var lastAttempt: [PollCategory: Date] = [:]
        var failureStreak: [PollCategory: Int] = [:]
        var successCount: [PollCategory: Int] = [:]
        var didSessionRecovery = false

        while !Task.isCancelled {
            // Every tick reads DRIVE; when a low-frequency category is due,
            // one of them rides along (one slow category per tick max).
            var categories: [PollCategory] = [.drive]
            let now = Date()
            if let due = PollCategory.allCases.first(where: { category in
                guard category != .drive else { return false }
                return now.timeIntervalSince(lastAttempt[category] ?? .distantPast) >= category.interval
            }) {
                categories.append(due)
            }

            var turnSucceeded = false
            var turnError: Error?

            for category in categories {
                lastAttempt[category] = Date()
                let startedAt = Date()
                do {
                    let data = try await fetchVehicleData(veh, category: category)
                    let ms = elapsedMs(startedAt)
                    if hasState(data, for: category) {
                        VehicleDataMapper.merge(data, into: &accumulated)
                        accumulated.updatedAt = Date()
                        snapshot = accumulated
                        turnSucceeded = true
                        let count = (successCount[category] ?? 0) + 1
                        successCount[category] = count
                        let wasFailing = (failureStreak[category] ?? 0) > 0
                        failureStreak[category] = 0
                        let summary = describe(data, category: category)
                        if wasFailing {
                            appendLog("\(category.title) 복구 성공 \(ms)ms · \(summary)")
                        } else {
                            appendLog("\(category.title) 성공 \(ms)ms · \(summary)")
                        }
                    } else {
                        // Response arrived and session is healthy, but the state
                        // block was empty (e.g. vehicle still booting).
                        turnSucceeded = true
                        appendLog("\(category.title) 응답 비어 있음 \(ms)ms")
                    }
                } catch {
                    if Task.isCancelled { return }
                    let ms = elapsedMs(startedAt)
                    turnError = error
                    failureStreak[category, default: 0] += 1
                    appendLog("\(category.title) 실패 \(ms)ms · \(friendly(error))")

                    if let teslaError = error as? TeslaError {
                        switch teslaError {
                        case .keyNotPaired:
                            appendLog("차량이 이 키를 승인하지 않았습니다. 설정에서 키 등록(addKey)을 진행하세요.")
                            let message = friendly(error)
                            lastError = message
                            status = .failed(message)
                            teardownSession()
                            return
                        case .noSession:
                            appendLog("세션이 끊어져 다시 연결합니다…")
                            do {
                                try await veh.startVCSECSession()
                                try await veh.startInfotainmentSession()
                                appendLog("세션 재연결 성공")
                            } catch {
                                appendLog("세션 재연결 실패: \(friendly(error))")
                            }
                        default:
                            break
                        }
                    }
                }
            }

            if turnSucceeded {
                consecutiveFailures = 0
                if status != .connected { status = .connected }
                lastError = nil
            } else {
                consecutiveFailures += 1
                let message = turnError.map { friendly($0) } ?? "차량 응답이 없습니다."
                if consecutiveFailures == 1 {
                    appendLog("데이터 수신 오류: \(message) (재시도)")
                }
                if consecutiveFailures == 5 && !didSessionRecovery {
                    didSessionRecovery = true
                    appendLog("연속 5회 실패 — 인포테인먼트 세션을 다시 맺어 봅니다…")
                    let retryStart = Date()
                    do {
                        try await veh.startInfotainmentSession()
                        appendLog("인포테인먼트 세션 재연결 성공 (\(elapsedMs(retryStart))ms)")
                    } catch {
                        appendLog("인포테인먼트 세션 재연결 실패 (\(elapsedMs(retryStart))ms): \(friendly(error))")
                    }
                }
                if consecutiveFailures >= 10 {
                    appendLog("차량 응답이 없어 연결을 해제합니다: \(message)")
                    lastError = message
                    status = .failed(message)
                    teardownSession()
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// Requests ONE state category so the encrypted response stays below the
    /// BLE MTU limit (combined requests are rejected with fault 25).
    private func fetchVehicleData(_ veh: TeslaVehicle, category: PollCategory) async throws -> CarServer_VehicleData {
        var action = CarServer_VehicleAction()
        var getData = CarServer_GetVehicleData()
        switch category {
        case .drive: getData.getDriveState = CarServer_GetDriveState()
        case .charge: getData.getChargeState = CarServer_GetChargeState()
        case .climate: getData.getClimateState = CarServer_GetClimateState()
        case .closures: getData.getClosuresState = CarServer_GetClosuresState()
        case .tirePressure: getData.getTirePressureState = CarServer_GetTirePressureState()
        }
        action.getVehicleData = getData
        let response = try await veh.sendVehicleAction(action)
        guard case .vehicleData(let data) = response.responseMsg else {
            throw TeslaError.malformedResponse("응답에 vehicleData가 없습니다")
        }
        return data
    }

    private func hasState(_ data: CarServer_VehicleData, for category: PollCategory) -> Bool {
        switch category {
        case .drive: return data.hasDriveState
        case .charge: return data.hasChargeState
        case .climate: return data.hasClimateState
        case .closures: return data.hasClosuresState
        case .tirePressure: return data.hasTirePressureState
        }
    }

    private func describe(_ data: CarServer_VehicleData, category: PollCategory) -> String {
        switch category {
        case .drive:
            let snap = VehicleDataMapper.snapshot(from: data)
            return "기어 \(snap.gear.rawValue) · \(Int(snap.speedKph.rounded()))km/h · \(Int(snap.powerKw.rounded()))kW"
        case .charge:
            let snap = VehicleDataMapper.snapshot(from: data)
            return "배터리 \(Int(snap.batteryPercent.rounded()))% · \(Int(snap.rangeKm.rounded()))km"
        case .climate:
            let snap = VehicleDataMapper.snapshot(from: data)
            let inside = snap.interiorTempC.map { String(format: "%.1f", $0) } ?? "-"
            let outside = snap.exteriorTempC.map { String(format: "%.1f", $0) } ?? "-"
            return "공조 \(snap.climateOn ? "켜짐" : "꺼짐") · 실내 \(inside)℃ · 외기 \(outside)℃"
        case .closures:
            let snap = VehicleDataMapper.snapshot(from: data)
            let lock = snap.locked.map { $0 ? "잠김" : "열림" } ?? "-"
            return "\(lock) · 문열림 \(snap.anyClosureOpen ? "있음" : "없음")"
        case .tirePressure:
            let snap = VehicleDataMapper.snapshot(from: data)
            let values = [snap.tiresPSI.frontLeft, snap.tiresPSI.frontRight, snap.tiresPSI.rearLeft, snap.tiresPSI.rearRight]
                .compactMap { $0 }
                .map { String(format: "%.0f", $0) }
            return values.isEmpty ? "값 없음" : "\(values.joined(separator: "/")) psi"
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
        let startedAt = Date()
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
            appendLog("BLE 연결됨 (\(elapsedMs(startedAt))ms). 키 등록 요청을 보냅니다. 차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인해 주세요.")

            let pairing = TeslaPairing(connector: ble)
            let requestStart = Date()
            do {
                try await pairing.requestPairing(
                    publicKey: key.publicKey,
                    role: .driver,
                    formFactor: .iosDevice
                )
                appendLog("키 등록 요청 완료 (\(elapsedMs(requestStart))ms). 차량 화면에서 승인을 확인한 뒤 '차량에 연결'을 눌러 주세요.")
            } catch let error as TeslaError where error == .timeout {
                appendLog("요청을 보냈습니다 (\(elapsedMs(requestStart))ms). 카드키를 대고 차량 화면에서 승인한 뒤 '차량에 연결'을 눌러 확인하세요.")
            } catch {
                if let te = error as? TeslaError, case .whitelistError(let code) = te, code == 13 {
                    let message = "이미 차량에 등록된 키입니다. '차량에 연결'만 누르시면 됩니다."
                    appendLog("\(message) (\(elapsedMs(requestStart))ms)")
                    lastError = message
                } else {
                    let message = friendly(error)
                    lastError = message
                    appendLog("키 등록 실패 (\(elapsedMs(requestStart))ms): \(message)")
                }
            }

            busy = false
            status = lastError == nil ? .disconnected : .failed(lastError ?? "")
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
            appendLog("키 등록 실패 (\(elapsedMs(startedAt))ms): \(message)")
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
        // 차량(BLE)·카카오 로그를 하나의 시간순 배열에 모읍니다. (AppLogStore)
        AppLogStore.shared.add(message, source: .vehicle)
    }

    private func ingestLibraryLog(level: Int, raw: String) {
        // Library format: "2027-01-02 14:00:00.123+0900 File.swift[12] fn(): message"
        // Keep everything after the first "): " so the function name prefix is dropped
        // but the whole diagnostic message (payload/fault/... before any trailing NSError
        // description) survives. build-22 kept only the LAST "): " piece, which reduced
        // "Process response failed for domain ...: TeslaError (domain=...)" to just
        // "TeslaError (...)".
        let short: String
        if let range = raw.range(of: "): ") {
            short = String(raw[range.upperBound...])
        } else {
            short = raw
        }
        if level >= LogLevel.error.rawValue {
            appendLog("BLE: \(short)")
            return
        }
        // Info-level lines: only the BLE session-handshake diagnostics are worth the log space.
        let lower = short.lowercased()
        let keywords = ["payload", "fault", "handshake", "session", "fallback", "hello", "dropped", "sigtype", "opstatus"]
        if keywords.contains(where: { lower.contains($0) }) || Self.containsStandaloneWord(lower, "tag") {
            appendLog("BLE: \(short)")
        }
    }

    /// "tag" 가 "stage"·"vintage" 같은 단어 안에 들어간 경우를 걸러내기 위한 간단한 단어 경계 검사.
    private static func containsStandaloneWord(_ text: String, _ word: String) -> Bool {
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: word, options: .caseInsensitive, range: searchRange) {
            let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : " "
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : " "
            let attachedBefore = before.isLetter || before.isNumber
            let attachedAfter = after.isLetter || after.isNumber
            if !attachedBefore && !attachedAfter { return true }
            searchRange = range.upperBound..<text.endIndex
        }
        return false
    }

    private func elapsedMs(_ since: Date) -> Int {
        Int(Date().timeIntervalSince(since) * 1000)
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
                return "차량이 이 키를 승인하지 않았습니다. 차량 화면에서 키 등록 상태를 확인하고, 필요하면 설정에서 키 등록(addKey)을 다시 진행하세요."
            case .vehicleBusy:
                return "차량이 바쁩니다. 잠시 후 다시 시도합니다."
            case .timeout:
                return "차량 응답 시간이 초과됐습니다."
            case .whitelistError(let code):
                if code == 13 {
                    return "이미 차량에 등록된 키입니다. '차량에 연결'만 누르시면 됩니다."
                }
                return "차량이 키 등록을 거부했습니다 (코드 \(code))."
            case .protocolFault(let code):
                let name = Self.faultName(code)
                return name.isEmpty
                    ? "차량이 요청을 거부했습니다 (fault \(code))."
                    : "차량이 요청을 거부했습니다 (fault \(code) · \(name))."
            case .infotainmentError(let details):
                return "차량 명령 오류: \(details)"
            case .malformedResponse(let details):
                return "차량 응답 형식이 올바르지 않습니다: \(details)"
            default:
                return te.errorDescription ?? error.localizedDescription
            }
        }
        return error.localizedDescription
    }

    private static func faultName(_ code: Int) -> String {
        switch code {
        case 1: return "BUSY"
        case 2: return "TIMEOUT"
        case 3: return "UNKNOWN_KEY_ID"
        case 4: return "INACTIVE_KEY"
        case 5: return "INVALID_SIGNATURE"
        case 6: return "INVALID_TOKEN_OR_COUNTER"
        case 7: return "INSUFFICIENT_PRIVILEGES"
        case 8: return "INVALID_DOMAINS"
        case 9: return "INVALID_COMMAND"
        case 10: return "DECODING"
        case 11: return "INTERNAL"
        case 12: return "WRONG_PERSONALIZATION"
        case 13: return "BAD_PARAMETER"
        case 14: return "KEYCHAIN_IS_FULL"
        case 15: return "INCORRECT_EPOCH"
        case 16: return "IV_INCORRECT_LENGTH"
        case 17: return "TIME_EXPIRED"
        case 20: return "TIME_TO_LIVE_TOO_LONG"
        case 21: return "REMOTE_ACCESS_DISABLED"
        case 24: return "REQUEST_MTU_EXCEEDED"
        case 25: return "RESPONSE_MTU_EXCEEDED · 응답 크기 초과"
        case 26: return "REPEATED_COUNTER"
        case 27: return "INVALID_KEY_HANDLE"
        case 28: return "REQUIRES_RESPONSE_ENCRYPTION"
        default: return ""
        }
    }
}
