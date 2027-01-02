import Combine
import CoreLocation
import CryptoKit
import Foundation
import MediaPlayer
import SwiftUI
import UIKit
import WebKit

/// 화면 · HUD 관련 저장 키 (네이티브 설정 ↔ 웹 클러스터가 UserDefaults 로 공유)
enum ClusterDisplayPrefs {
    static let hudModeKey = "clusterHudMode"
}

// MARK: - 가로 주행 중 지도 터치 통과 상태

/// 가로(주행) 화면에서 실제 카카오내비 지도(KNNaviView)가 보일 때,
/// WKWebView 가 지도 터치(두 손가락 확대·드래그 이동)를 가로채지 않고
/// 아래 지도로 통과시킬지 판단하는 공유 상태입니다.
/// - `ClusterWebBridge` 가 JS 브리지 메시지(`hudTouchState`)와 길안내 상태로 갱신합니다.
/// - `ClusterPassthroughWebView.hitTest` 가 이 상태를 읽습니다.
final class ClusterTouchState {
    /// 실제 카카오내비 지도(KNNaviView)가 웹뷰 뒤에 보이는 중인지 (길안내 중).
    var isNativeMapVisible = false
    /// 세로(검색) 화면인지. 세로 화면은 기존처럼 웹뷰가 전체 터치를 받습니다.
    var isPortrait = false
    /// 검색 오버레이·설정 드로어 등 화면을 덮는 오버레이가 열려 있는지.
    var isOverlayOpen = false
    /// 웹뷰 좌표(포인트) 기준의 인터랙티브 HUD 영역 (우측 상단 BLE·검색·설정 버튼).
    var interactiveRects: [CGRect] = []
    /// build-20: 세로 경로 선택 화면에서 실제 지도(MKMapView)가 웹뷰 뒤에 떠 있는지.
    var isRouteMapActive = false
    /// build-20: 지도 터치를 MKMapView 로 통과시킬 영역 (웹뷰 포인트 좌표).
    var routeMapRect: CGRect = .zero
    /// build-20: 지도 위에서 웹뷰가 직접 받아야 하는 버튼(경로 화면 상단바) 영역.
    var routeMapInteractiveRects: [CGRect] = []

    /// 지도 터치를 아래 KNNaviView 로 통과시킬 상태인지.
    var isPassthroughActive: Bool {
        isNativeMapVisible && !isPortrait && !isOverlayOpen
    }
}

// MARK: - 방향 전환 (세로 검색 ↔ 가로 주행)

/// WKWebView 안의 세로/가로 전환 버튼이 기기 화면 방향을 실제로 돌리도록 요청합니다.
/// (Info.plist 의 UISupportedInterfaceOrientations 에 세로·가로가 모두 등록되어 있어야 합니다.)
@MainActor
enum OrientationController {
    static func request(portrait: Bool, onFailure: (() -> Void)? = nil) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            onFailure?()
            return
        }
        let masks: [UIInterfaceOrientationMask] = portrait ? [.portrait] : [.landscapeRight, .landscapeLeft]
        attempt(scene: scene, masks: masks, onFailure: onFailure)
    }

    private static func attempt(scene: UIWindowScene, masks: [UIInterfaceOrientationMask], onFailure: (() -> Void)?) {
        guard let mask = masks.first else {
            onFailure?()
            return
        }
        let remaining = Array(masks.dropFirst())
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            print("[MyNv] orientation request failed: \(error.localizedDescription)")
            Task { @MainActor in
                attempt(scene: scene, masks: remaining, onFailure: onFailure)
            }
        }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

// MARK: - 딥링크 (teslacluster:// / mynv://)

enum TeslaDeepLink: Equatable {
    case nav(dest: String, dlat: Double?, dlng: Double?, via: String?, vlat: Double?, vlng: Double?)
    case addVia(name: String, lat: Double?, lng: Double?)

    /// `teslacluster://nav?dest=...&dlat=...&dlng=...&via=...&vlat=...&vlng=...`
    /// `teslacluster://addvia?name=...&lat=...&lng=...`
    /// (`mynv://` 스킴도 동일하게 동작합니다.)
    static func parse(_ url: URL) -> TeslaDeepLink? {
        guard let scheme = url.scheme?.lowercased(), scheme == "teslacluster" || scheme == "mynv" else { return nil }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        let host = (comps.host ?? "").lowercased()
        let path = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let action = host.isEmpty ? path : host
        let items = comps.queryItems ?? []

        func value(_ names: String...) -> String? {
            for name in names {
                if let raw = items.first(where: { $0.name.lowercased() == name.lowercased() })?.value {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            return nil
        }
        func number(_ names: String...) -> Double? {
            for name in names {
                if let text = value(name), let parsed = Double(text), parsed.isFinite { return parsed }
            }
            return nil
        }

        switch action {
        case "nav":
            guard let dest = value("dest", "dname", "name") else { return nil }
            return .nav(dest: dest,
                        dlat: number("dlat"),
                        dlng: number("dlng"),
                        via: value("via", "vname"),
                        vlat: number("vlat"),
                        vlng: number("vlng"))
        case "addvia":
            guard let name = value("name", "via", "dest") else { return nil }
            return .addVia(name: name, lat: number("lat", "vlat"), lng: number("lng", "vlng"))
        default:
            return nil
        }
    }
}

// MARK: - Swift ↔ WKWebView 브리지

/// cluster.html(MyNv 웹 클러스터)과 Swift(BLE·카카오내비·설정)를 잇는 브리지.
/// - Swift → JS: `window.TeslaCluster.*` (update / setNativeMap / setLanes / setSearchResults / openRoutePreview ...)
/// - JS → Swift: `window.webkit.messageHandlers.teslaBridge.postMessage({ type: ... })`
@MainActor
final class ClusterWebBridge: NSObject, ObservableObject {

    private weak var webView: WKWebView?
    private weak var controller: VehicleController?
    private weak var navi: KakaoNaviManager?
    private var onOpenSettings: ((Bool) -> Void)?

    private var isWebReady = false
    private var pendingJS: [String] = []
    private var pendingDeepURL: URL?
    private var timer: Timer?
    private var searchCancellable: AnyCancellable?

    private var lastPayloadJSON = ""
    private var lastNativeMap: Bool?
    private var lastNativeLocHidden: Bool?
    private var lastLanesJSON = ""
    private var lastSearchJSON = ""

    /// 웹뷰 hitTest 와 공유하는 지도 터치 통과 상태.
    let touchState = ClusterTouchState()

    /// build-20: 세로 경로 선택 화면의 실제 지도(MKMapView) 모델.
    /// KNSDK KNRoute.routePolylineWGS84 실제 경로 좌표만 이 모델을 통해 지도에 그립니다.
    let routeMap = RoutePreviewMapModel()
    private var lastNativeRouteMap: Bool?

    private var musicTitle: String?
    private var musicArtist: String?
    private var musicTick = 0
    private var effEMA: Double?

    private struct PendingStart {
        let name: String
        let address: String
        let via: KakaoNaviPlace?
        let priority: Int
        let avoidFare: Bool
    }
    private var pendingSearchStart: PendingStart?

    // MARK: Lifecycle

    func configure(controller: VehicleController, navi: KakaoNaviManager, onOpenSettings: @escaping (Bool) -> Void) {
        self.onOpenSettings = onOpenSettings
        if self.controller != nil { return }
        self.controller = controller
        self.navi = navi

        searchCancellable = navi.$searchResults
            .receive(on: RunLoop.main)
            .sink { [weak self] places in
                Task { @MainActor in self?.handleSearchResults(places) }
            }

        startTimer()
        refreshNowPlaying()
        if let pending = pendingDeepURL {
            pendingDeepURL = nil
            handleDeepLink(pending)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        searchCancellable?.cancel()
        searchCancellable = nil
    }

    func attach(webView: WKWebView) {
        self.webView = webView
        isWebReady = false
        lastPayloadJSON = ""
        lastNativeMap = nil
        lastNativeLocHidden = nil
        lastLanesJSON = ""
        lastSearchJSON = ""
        touchState.isNativeMapVisible = false
        touchState.isPortrait = false
        touchState.isOverlayOpen = false
        touchState.interactiveRects = []
        touchState.isRouteMapActive = false
        touchState.routeMapRect = .zero
        touchState.routeMapInteractiveRects = []
        lastNativeRouteMap = nil
        routeMap.reset()
    }

    func webViewDidFinishLoad(_ webView: WKWebView) {
        self.webView = webView
        isWebReady = true
        lastPayloadJSON = ""
        lastNativeMap = nil
        lastNativeLocHidden = nil
        lastLanesJSON = ""
        lastSearchJSON = ""
        lastNativeRouteMap = nil
        // 저장된 HUD 모드를 먼저 적용합니다.
        let hud = UserDefaults.standard.string(forKey: ClusterDisplayPrefs.hudModeKey) ?? "off"
        if let literal = Self.jsLiteral(hud) {
            evaluate("window.TeslaCluster.setHudMode(\(literal))")
        }
        let queued = pendingJS
        pendingJS = []
        queued.forEach { evaluate($0) }
    }

    // MARK: Timer / push loop

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard isWebReady, let controller, let navi else { return }
        musicTick += 1
        if musicTick % 10 == 0 { refreshNowPlaying() }
        send(buildPayload(controller: controller, navi: navi))
        updateNativeMapFlag(controller: controller, navi: navi)
        updateNativeLocHiddenFlag(controller: controller, navi: navi)
    }

    private func updateNativeLocHiddenFlag(controller: VehicleController, navi: KakaoNaviManager) {
        let hidden = !controller.isDemoMode && navi.isGuidanceActive && navi.nativeLocButtonHidden
        if lastNativeLocHidden != hidden {
            lastNativeLocHidden = hidden
            evaluate("window.TeslaCluster.setNativeLocButtonHidden(\(hidden ? "true" : "false"))")
        }
    }

    private func evaluate(_ script: String) {
        guard isWebReady, let webView else {
            pendingJS.append(script)
            return
        }
        webView.evaluateJavaScript(script) { _, error in
            if let error {
                print("[MyNv] JS evaluation error: \(error.localizedDescription)")
            }
        }
    }

    private func send(_ payload: [String: Any]) {
        guard let json = Self.jsonString(payload) else { return }
        if json == lastPayloadJSON { return }
        lastPayloadJSON = json
        evaluate("window.TeslaCluster.update(\(json))")
    }

    private func syncLanes(_ lanes: [[String: Any]]) {
        guard let json = Self.jsonString(lanes) else { return }
        if json == lastLanesJSON { return }
        lastLanesJSON = json
        evaluate("window.TeslaCluster.setLanes(\(json))")
    }

    private func updateNativeMapFlag(controller: VehicleController, navi: KakaoNaviManager) {
        // 카카오내비 KNNaviView(실지도)가 붙어 있을 때만 HTML 목업 지도를 숨깁니다.
        let visible = !controller.isDemoMode && navi.isGuidanceActive
        touchState.isNativeMapVisible = visible
        if lastNativeMap != visible {
            lastNativeMap = visible
            evaluate("window.TeslaCluster.setNativeMap(\(visible ? "true" : "false"))")
        }
    }

    // MARK: Payload (BLE·카카오내비 → HTML)

    private func buildPayload(controller: VehicleController, navi: KakaoNaviManager) -> [String: Any] {
        var p: [String: Any] = [:]
        let demo = controller.isDemoMode
        let connected = controller.status == .connected
        let hasVehicle = demo || connected
        let snap = controller.snapshot
        let guiding = !demo && (navi.isGuidanceActive || navi.sdkState.isGuiding)

        // 속도·출력·기어
        let speed: Double = hasVehicle ? snap.speedKph : (guiding ? navi.gpsSpeedKph : 0)
        p["speed"] = sanitize(speed)
        p["powerKw"] = sanitize(hasVehicle ? snap.powerKw : 0)
        p["gear"] = hasVehicle ? snap.gear.rawValue : "–"

        // 배터리·주행가능거리
        if hasVehicle {
            p["batteryPct"] = sanitize(snap.batteryPercent)
            p["rangeKm"] = sanitize(snap.rangeKm)
        } else {
            p["batteryPct"] = NSNull()
            p["rangeKm"] = NSNull()
        }

        // 온도
        if hasVehicle, let outside = snap.exteriorTempC {
            p["outsideTempC"] = sanitize(outside)
        } else {
            p["outsideTempC"] = NSNull()
        }
        if hasVehicle, let inside = snap.interiorTempC {
            p["insideTempC"] = sanitize(inside)
        } else {
            p["insideTempC"] = NSNull()
        }

        p["doorOpen"] = hasVehicle && snap.anyClosureOpen
        p["bleState"] = demo ? "demo" : (connected ? "connected" : "offline")

        // 전비(km/kWh): 주행 중 순간값(속도 km/h ÷ 출력 kW)을 지수평활
        if hasVehicle, speed > 5, snap.powerKw > 1 {
            let inst = min(max(speed / snap.powerKw, 0.5), 15.0)
            effEMA = effEMA == nil ? inst : (effEMA! * 0.85 + inst * 0.15)
        }
        if hasVehicle, let eff = effEMA {
            p["efficiencyKmPerKwh"] = sanitize(eff)
        } else {
            p["efficiencyKmPerKwh"] = NSNull()
        }

        // 공기압 경고: 2.4 bar(약 35 psi) 미만 타이어가 있을 때만
        if hasVehicle, let low = lowestTire(snap) {
            p["tpmsAlert"] = true
            p["tpmsText"] = "⚠ 공기압 · \(low.0) \(Int(low.1.rounded())) psi"
        } else {
            p["tpmsAlert"] = false
        }

        // 재생 음악 (시스템 Now Playing — 실제 재생 중인 곡만)
        p["showMusic"] = musicTitle != nil
        p["musicTitle"] = musicTitle ?? ""
        p["musicArtist"] = musicArtist ?? ""

        // HUD 모드 (네이티브 설정에서 바꾸면 다음 tick 에 반영)
        p["hudMode"] = UserDefaults.standard.string(forKey: ClusterDisplayPrefs.hudModeKey) ?? "off"

        // 길안내(TBT·차선·단속카메라)
        if demo {
            let active = navi.demoGuidanceActive
            p["navActive"] = active
            p["navDestName"] = active ? navi.demoDestinationName : ""
            // 데모: 샘플 ETA·교통 패턴(실측값 아님). 비활성이면 --/숨김.
            if active {
                p["remainDistanceM"] = 3300
                p["remainTimeS"] = 840
                p["etaProgress"] = 0.45
            } else {
                p["remainDistanceM"] = NSNull()
                p["remainTimeS"] = NSNull()
                p["etaProgress"] = NSNull()
            }
            p["etaTrafficDemo"] = active
            p["tbtVisible"] = active
            p["tbtDist"] = 320
            p["tbtRoad"] = "영동대로"
            p["laneVisible"] = active
            p["laneDist"] = 450
            syncLanes(active ? [
                ["kind": "uturn", "active": false],
                ["kind": "straight", "active": true],
                ["kind": "straight", "active": true],
                ["kind": "right", "active": false],
            ] : [])
            p["showCam"] = active
            p["speedLimit"] = 80
            p["camType"] = "고정식 단속"
            p["camDist"] = 350
            p["overspeedAlert"] = active
        } else if guiding {
            p["navActive"] = true
            p["navDestName"] = navi.destinationName ?? ""
            // 실제 길안내: 남은 거리·시간 실시간 전달 (혼잡도 API가 없어 진행 바는 단색 파랑)
            p["remainDistanceM"] = navi.remainDistanceM
            p["remainTimeS"] = navi.remainTimeS
            if let progress = navi.etaProgress {
                p["etaProgress"] = progress
            } else {
                p["etaProgress"] = NSNull()
            }
            p["etaTrafficDemo"] = false

            let guide = navi.turnGuide
            let hasTbt = guide.rgCode >= 0
            p["tbtVisible"] = hasTbt
            if hasTbt {
                p["tbtDist"] = max(0, guide.distanceM)
                let name = guide.displayName
                p["tbtRoad"] = name.isEmpty ? (navi.destinationName ?? "길안내") : name
            }

            var laneList: [[String: Any]] = []
            if !guide.lanes.isEmpty {
                laneList = guide.lanes.map { lane in
                    ["kind": Self.laneKind(turnType: lane.turnType), "active": lane.isSuggested]
                }
            }
            syncLanes(laneList)
            p["laneVisible"] = !laneList.isEmpty
            p["laneDist"] = max(0, guide.laneDistanceM)

            let cam = navi.camera
            p["showCam"] = cam.active
            p["speedLimit"] = cam.active ? cam.limit : 0
            p["camType"] = cam.kind.isEmpty ? "단속카메라" : cam.kind
            p["camDist"] = cam.active ? max(0, cam.distanceM) : 0
            p["overspeedAlert"] = cam.active
        } else {
            p["navActive"] = false
            p["navDestName"] = ""
            p["remainDistanceM"] = NSNull()
            p["remainTimeS"] = NSNull()
            p["etaProgress"] = NSNull()
            p["etaTrafficDemo"] = false
            p["tbtVisible"] = false
            p["laneVisible"] = false
            p["showCam"] = false
            p["speedLimit"] = 0
            p["camType"] = ""
            p["camDist"] = 0
            p["overspeedAlert"] = false
            syncLanes([])
        }
        return p
    }

    private func sanitize(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }

    private func lowestTire(_ snap: VehicleSnapshot) -> (String, Double)? {
        let tires: [(String, Double?)] = [
            ("앞좌", snap.tiresPSI.frontLeft),
            ("앞우", snap.tiresPSI.frontRight),
            ("뒤좌", snap.tiresPSI.rearLeft),
            ("뒤우", snap.tiresPSI.rearRight),
        ]
        var low: (String, Double)?
        for (name, value) in tires {
            guard let value, value > 0, value < 35.0 else { continue }
            if low == nil || value < low!.1 { low = (name, value) }
        }
        return low
    }

    private static func laneKind(turnType: Int) -> String {
        let left = turnType & 1 != 0
        let straight = turnType & 2 != 0
        let right = turnType & 4 != 0
        let uTurn = turnType & 8 != 0
        if uTurn && !straight { return "uturn" }
        if left && !straight && !right { return "left" }
        if right && !straight && !left { return "right" }
        if left && straight && !right { return "left" }
        if right && straight && !left { return "right" }
        return "straight"
    }

    private func refreshNowPlaying() {
        var title: String?
        var artist: String?
        // 1) 시스템 Now Playing (Apple Music·YouTube Music·Spotify 등 모든 재생 앱).
        //    재생 중(playbackRate > 0)일 때만 표시하고, 일시정지·재생 종료면 숨깁니다.
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        let rate = (info?[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber)?.doubleValue
        if let rate, rate > 0.01 {
            let rawTitle = (info?[MPMediaItemPropertyTitle] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawArtist = (info?[MPMediaItemPropertyArtist] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let rawTitle, !rawTitle.isEmpty { title = rawTitle }
            if let rawArtist, !rawArtist.isEmpty { artist = rawArtist }
        }
        // 2) 미디어 보관함 접근이 이미 허용된 경우에만 시스템 음악 플레이어를 보조 확인.
        //    (권한 요청 팝업은 띄우지 않습니다. 권한이 없거나 재생 중이 아니면 빈 상태 → 숨김)
        if title == nil, MPMediaLibrary.authorizationStatus() == .authorized {
            let player = MPMusicPlayerController.systemMusicPlayer
            if player.playbackState == .playing, let item = player.nowPlayingItem {
                let rawTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let rawArtist = item.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let rawTitle, !rawTitle.isEmpty { title = rawTitle }
                if let rawArtist, !rawArtist.isEmpty { artist = rawArtist }
            }
        }
        let newTitle = title
        let newArtist = artist
        if newTitle != musicTitle { musicTitle = newTitle }
        if newArtist != musicArtist { musicArtist = newArtist }
    }

    // MARK: Search results (KakaoNaviManager → JS)

    private func handleSearchResults(_ places: [KakaoNaviPlace]) {
        sendSearchResults(places)
        if let pending = pendingSearchStart, let first = places.first {
            pendingSearchStart = nil
            navi?.startGuidance(to: first,
                                via: pending.via.map { [$0] } ?? [],
                                priority: pending.priority,
                                avoidFare: pending.avoidFare)
        }
    }

    private func sendSearchResults(_ places: [KakaoNaviPlace]) {
        let list: [[String: Any]] = places.map { place in
            // poiId 가 비어 있을 때 검색 순번("r-0", "r-1" …)을 쓰면 검색마다 다른 장소가
            // 같은 ID 를 갖게 되어 즐겨찾기가 서로 섞입니다. 이름·주소로 만든 장소 고유의
            // 안정 ID 를 씁니다. (cluster.html 의 stableIdFor() 와 같은 규칙)
            let placeId = place.poiId.isEmpty
                ? Self.stablePlaceId(name: place.name, address: place.address)
                : place.poiId
            var dict: [String: Any] = [
                "id": placeId,
                "name": place.name,
                "sub": place.address,
            ]
            if place.latitude != 0 || place.longitude != 0 {
                dict["lat"] = place.latitude
                dict["lng"] = place.longitude
            }
            if let dist = navi?.distanceText(to: place) {
                dict["dist"] = dist
            }
            return dict
        }
        guard let json = Self.jsonString(list) else { return }
        if json == lastSearchJSON { return }
        lastSearchJSON = json
        evaluate("window.TeslaCluster.setSearchResults(\(json))")
    }

    /// 장소의 "정규화한 이름|주소" 로 만든 안정 ID ("k-" + SHA-256 앞 16자리).
    /// 검색 순번이나 좌표(반올림 차이)에 기대지 않아 구버전에 저장된 즐겨찾기도
    /// 같은 규칙으로 이전·비교할 수 있습니다. cluster.html 의 stableIdFor() 와 동일합니다.
    static func stablePlaceId(name: String, address: String) -> String {
        let key = "\(normalizePlaceKeyPart(name))|\(normalizePlaceKeyPart(address))"
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "k-\(hex)"
    }

    /// NFC 정규화 · 공백 하나로 접기 · 앞뒤 공백 제거 · 소문자.
    private static func normalizePlaceKeyPart(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    // MARK: Deep link

    func handleDeepLink(_ url: URL) {
        guard let link = TeslaDeepLink.parse(url) else { return }
        guard isWebReady, controller != nil else {
            pendingDeepURL = url
            return
        }
        switch link {
        case let .nav(dest, dlat, dlng, viaName, vlat, vlng):
            var dict: [String: Any] = ["name": dest]
            if let dlat, let dlng, isValidKoreaCoordinate(lat: dlat, lng: dlng) {
                dict["lat"] = dlat
                dict["lng"] = dlng
            }
            if let viaName {
                var via: [String: Any] = ["name": viaName]
                if let vlat, let vlng, isValidKoreaCoordinate(lat: vlat, lng: vlng) {
                    via["lat"] = vlat
                    via["lng"] = vlng
                }
                dict["via"] = via
            }
            if let json = Self.jsonString(dict) {
                evaluate("window.TeslaCluster.openRoutePreview(\(json))")
            }
        case let .addVia(name, lat, lng):
            // 안내 중 목적지가 있으면 그 목적지 + 새 경유지로, 없으면 경유지 자체를 목적지로 엽니다.
            var dest: [String: Any]
            if let last = navi?.lastDestinationPlace {
                dest = ["name": last.name, "address": last.address]
                if last.latitude != 0 || last.longitude != 0 {
                    dest["lat"] = last.latitude
                    dest["lng"] = last.longitude
                }
                var via: [String: Any] = ["name": name]
                if let lat, let lng, isValidKoreaCoordinate(lat: lat, lng: lng) {
                    via["lat"] = lat
                    via["lng"] = lng
                }
                dest["via"] = via
            } else {
                dest = ["name": name]
                if let lat, let lng, isValidKoreaCoordinate(lat: lat, lng: lng) {
                    dest["lat"] = lat
                    dest["lng"] = lng
                }
            }
            if let json = Self.jsonString(dest) {
                evaluate("window.TeslaCluster.openRoutePreview(\(json))")
            }
        }
    }

    // MARK: JS → Swift messages

    private func handleMessage(_ body: [String: Any]) {
        guard let type = body["type"] as? String else { return }
        switch type {
        case "openSettings":
            onOpenSettings?(false)
        case "openPairing":
            onOpenSettings?(true)
        case "orientation":
            let portrait = doubleValue(body["portrait"]).map { $0 != 0 } ?? true
            OrientationController.request(portrait: portrait) { [weak self] in
                Task { @MainActor in
                    // 기기 회전 요청이 실패하면 화면 모드도 원래대로 되돌립니다.
                    self?.evaluate("window.setOrientationMode(\(portrait ? "false" : "true"))")
                }
            }
        case "startRoute":
            handleStartRoute(body)
        case "routeOptions":
            handleRouteOptionsRequest(body)
        case "stopNavigation":
            navi?.stopGuidance()
        case "recenterMap":
            // 가로 주행 HUD 의 다크 "현위치로" 버튼 → 숨겨 둔 카카오 현위치로 버튼/내부 API 로 복귀
            navi?.recenterMap()
        case "routeMapState":
            // 빌드20: 세로 경로 선택 화면의 지도 영역·시트 위치 (지도 터치 통과 + MKMapView 맞춤용)
            handleRouteMapState(body)
        case "selectRouteOption":
            // 빌드20: 경로 카드 선택 → MKMapView 의 파랑 강조 경로를 그 옵션으로 바꾸고 다시 맞춤
            if let key = body["key"] as? String {
                routeMap.select(key: key)
                syncRouteMapTouchState()
            }
        case "search":
            let query = (body["query"] as? String) ?? ""
            navi?.search(query)
        case "vehicleControl":
            let action = (body["action"] as? String) ?? ""
            switch action {
            case "lock": controller?.toggleLock()
            case "trunk": controller?.toggleTrunk()
            case "frunk": controller?.openFrunk()
            case "climate": controller?.toggleClimate()
            default: break
            }
        case "hudMode":
            if let mode = body["mode"] as? String,
               ["off", "flip-y", "flip-x"].contains(mode) {
                UserDefaults.standard.set(mode, forKey: ClusterDisplayPrefs.hudModeKey)
            }
        case "hudTouchState":
            // 가로 주행 중 지도 터치 통과(hitTest) 판단에 쓰는 화면 상태.
            if let native = boolValue(body["nativeMap"]) { touchState.isNativeMapVisible = native }
            if let portrait = boolValue(body["portrait"]) {
                touchState.isPortrait = portrait
                if !portrait {
                    // 가로(주행)로 전환되면 세로 경로 선택 지도는 즉시 숨깁니다.
                    routeMap.hide()
                    syncRouteMapTouchState()
                    syncNativeRouteMapFlag()
                }
            }
            if let overlay = boolValue(body["overlayOpen"]) { touchState.isOverlayOpen = overlay }
            var rects: [CGRect] = []
            if let r = body["barRect"] as? [String: Any],
               let x = doubleValue(r["x"]), let y = doubleValue(r["y"]),
               let w = doubleValue(r["w"]), let h = doubleValue(r["h"]),
               w > 0, h > 0 {
                rects.append(CGRect(x: x, y: y, width: w, height: h))
            }
            touchState.interactiveRects = rects
        default:
            break
        }
    }

    private func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        return nil
    }

    /// 세로 경로 선택 화면: 선택한 목적지(·경유지)의 5개 경로 옵션을 실제 KNSDK 로 계산해 JS 로 돌려줍니다.
    private func handleRouteOptionsRequest(_ body: [String: Any]) {
        let requestId = (body["requestId"] as? String) ?? ""
        guard let dest = body["destination"] as? [String: Any] else {
            sendRouteOptionsError(requestId: requestId, message: "목적지 정보가 올바르지 않습니다.")
            return
        }
        // 새 목적지의 경로를 계산하기 전에 이전 목적지의 실제 지도 경로는 지웁니다. (가짜/이전 경로 금지)
        routeMap.clear()
        syncRouteMapTouchState()
        syncNativeRouteMapFlag()
        let name = ((dest["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let address = (dest["address"] as? String) ?? ""
        let lat = doubleValue(dest["lat"])
        let lng = doubleValue(dest["lng"])
        let via = viaPlace(from: body["via"] as? [String: Any])

        if let lat, let lng, isValidKoreaCoordinate(lat: lat, lng: lng) {
            let place = KakaoNaviPlace.place(name: name.isEmpty ? address : name,
                                             address: address,
                                             longitude: lng,
                                             latitude: lat)
            requestRouteOptions(requestId: requestId, place: place, via: via)
        } else if !name.isEmpty {
            // 좌표가 없는 딜링크/경유지 → 이름으로 장소를 찾은 뒤 첫 결과로 계산합니다.
            navi?.findFirstPlace(named: name) { [weak self] place, message in
                guard let self else { return }
                if let place {
                    self.requestRouteOptions(requestId: requestId, place: place, via: via)
                } else {
                    self.sendRouteOptionsError(requestId: requestId, message: message ?? "목적지를 찾지 못했습니다.")
                }
            }
        } else {
            sendRouteOptionsError(requestId: requestId, message: "목적지 정보가 올바르지 않습니다.")
        }
    }

    private func requestRouteOptions(requestId: String, place: KakaoNaviPlace, via: KakaoNaviPlace?) {
        navi?.fetchRouteOptions(to: place, via: via.map { [$0] } ?? []) { [weak self] options, message in
            guard let self else { return }
            if let options, !options.isEmpty {
                // build-20: 실제 지도(MKMapView)에 그릴 실제 경로 좌표 (KNSDK KNRoute.routePolylineWGS84 결과)
                let paths: [RoutePreviewMapModel.RoutePath] = options.compactMap { option in
                    guard let key = option["key"] as? String else { return nil }
                    let coordinates = Self.coordinates(fromPolyline: option["polyline"])
                    guard coordinates.count >= 2 else { return nil }
                    // build-22: 중복 경로 판정용 실측 값 (거리 m · 시간 s · 통행료 원)
                    return RoutePreviewMapModel.RoutePath(key: key,
                                                          coordinates: coordinates,
                                                          mergedKeys: [key],
                                                          distanceM: Self.intValue(option["distanceM"]),
                                                          timeS: Self.intValue(option["timeS"]),
                                                          tollWon: Self.intValue(option["tollWon"]))
                }
                let destination: CLLocationCoordinate2D? = {
                    guard place.latitude != 0 || place.longitude != 0 else { return nil }
                    return CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
                }()
                let viaCoordinate: CLLocationCoordinate2D? = {
                    guard let via, via.latitude != 0 || via.longitude != 0 else { return nil }
                    return CLLocationCoordinate2D(latitude: via.latitude, longitude: via.longitude)
                }()
                self.routeMap.setRoutes(paths,
                                        selectedKey: nil,
                                        destinationName: place.name,
                                        destination: destination,
                                        via: viaCoordinate)
                self.syncRouteMapTouchState()
                self.syncNativeRouteMapFlag()

                var payload: [String: Any] = ["requestId": requestId, "options": options]
                payload["destinationName"] = place.name
                if let json = Self.jsonString(payload) {
                    self.evaluate("window.TeslaCluster.setRouteOptions(\(json))")
                }
            } else {
                self.sendRouteOptionsError(requestId: requestId, message: message ?? "경로를 계산하지 못했습니다.")
            }
        }
    }

    /// KNSDK polyline([[lat, lng], ...]) 을 CLLocationCoordinate2D 배열로 변환합니다. (대한민국 범위만)
    private static func coordinates(fromPolyline raw: Any?) -> [CLLocationCoordinate2D] {
        guard let list = raw as? [Any] else { return [] }
        var result: [CLLocationCoordinate2D] = []
        result.reserveCapacity(list.count)
        for item in list {
            guard let pair = item as? [Any], pair.count >= 2,
                  let lat = numberValue(pair[0]), let lng = numberValue(pair[1]) else { continue }
            guard lat >= 33.0, lat <= 39.5, lng >= 124.0, lng <= 133.0 else { continue }
            result.append(CLLocationCoordinate2D(latitude: lat, longitude: lng))
        }
        return result
    }

    private static func numberValue(_ raw: Any) -> Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        return nil
    }

    /// build-22: KNSDK 경로 옵션의 정수 실측 값(거리 m · 시간 s · 통행료 원). 없으면 -1.
    private static func intValue(_ raw: Any?) -> Int {
        guard let number = raw as? NSNumber else { return -1 }
        return number.intValue
    }

    /// build-20: 세로 경로 선택 지도 영역·시트 상단을 모델에 반영하고 터치 통과 상태를 맞춥니다.
    private func handleRouteMapState(_ body: [String: Any]) {
        let visible = boolValue(body["visible"]) ?? false
        let mapRect = rectValue(body["mapRect"]) ?? .zero
        var interactive: [CGRect] = []
        if let r = rectValue(body["topBarRect"]) { interactive.append(r) }
        if let list = body["interactiveRects"] as? [[String: Any]] {
            for item in list {
                if let r = rectValue(item) { interactive.append(r) }
            }
        }
        let sheetTop = doubleValue(body["sheetTop"]).map { CGFloat($0) } ?? 0
        let topInset = doubleValue(body["topInset"]).map { CGFloat($0) } ?? 0
        routeMap.setScreen(visible: visible,
                           mapRect: mapRect,
                           interactiveRects: interactive,
                           sheetTop: sheetTop,
                           topInset: topInset)
        syncRouteMapTouchState()
        syncNativeRouteMapFlag()
    }

    private func syncRouteMapTouchState() {
        touchState.isRouteMapActive = routeMap.isVisible
        touchState.routeMapRect = routeMap.mapRect
        touchState.routeMapInteractiveRects = routeMap.interactiveRects
    }

    /// 실제 지도(MKMapView)가 켜졌을 때만 JS 에 알려 웹뷰 배경을 투명으로 비웁니다. (가짜 지도 없음)
    private func syncNativeRouteMapFlag() {
        let on = routeMap.isVisible
        guard lastNativeRouteMap != on else { return }
        lastNativeRouteMap = on
        evaluate("window.TeslaCluster.setNativeRouteMap(\(on ? "true" : "false"))")
    }

    private func rectValue(_ raw: Any?) -> CGRect? {
        guard let dict = raw as? [String: Any],
              let x = doubleValue(dict["x"]), let y = doubleValue(dict["y"]),
              let w = doubleValue(dict["w"]), let h = doubleValue(dict["h"]),
              w > 0, h > 0 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func sendRouteOptionsError(requestId: String, message: String) {
        // 실제 경로 좌표를 받지 못했으므로 지도의 이전 경로도 지웁니다. (가짜 지도·경로 금지)
        routeMap.clear()
        syncRouteMapTouchState()
        syncNativeRouteMapFlag()
        var payload: [String: Any] = ["requestId": requestId, "options": [], "message": message]
        payload["error"] = true
        if let json = Self.jsonString(payload) {
            evaluate("window.TeslaCluster.setRouteOptions(\(json))")
        }
    }

    private func handleStartRoute(_ body: [String: Any]) {
        guard let dest = body["destination"] as? [String: Any] else { return }
        // 길안내를 시작하면 세로 경로 선택 지도는 내려갑니다.
        routeMap.hide()
        syncRouteMapTouchState()
        syncNativeRouteMapFlag()
        let name = ((dest["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let address = (dest["address"] as? String) ?? ""
        let lat = doubleValue(dest["lat"])
        let lng = doubleValue(dest["lng"])
        let routeKey = (body["routeKey"] as? String) ?? "rec"
        let via = viaPlace(from: body["via"] as? [String: Any])
        let priority = Self.priority(for: routeKey)
        let avoidFare = routeKey == "free"

        if let lat, let lng, isValidKoreaCoordinate(lat: lat, lng: lng) {
            let place = KakaoNaviPlace.place(name: name.isEmpty ? address : name,
                                             address: address,
                                             longitude: lng,
                                             latitude: lat)
            navi?.startGuidance(to: place,
                                via: via.map { [$0] } ?? [],
                                priority: priority,
                                avoidFare: avoidFare)
        } else if !name.isEmpty {
            // 좌표가 없는 딥링크/경유지 → 이름으로 장소 검색 후 첫 결과로 안내를 시작합니다.
            pendingSearchStart = PendingStart(name: name, address: address, via: via, priority: priority, avoidFare: avoidFare)
            navi?.search(name)
        } else {
            navi?.guidanceError = "목적지 정보가 올바르지 않습니다."
        }
    }

    /// 웹 경로 카드 key → KNSDK KNRoutePriority (0 추천, 1 시간, 2 거리, 3 고속도로, 4 큰길, 5 선호)
    private static func priority(for routeKey: String) -> Int {
        switch routeKey {
        case "fast": return 1   // 시간 우선
        case "free": return 2   // 거리 우선 + 유료도로 회피
        case "hw": return 3     // 고속도로 우선
        case "wide": return 4   // 큰길 우선
        default: return 0       // 내비추천
        }
    }

    private func viaPlace(from dict: [String: Any]?) -> KakaoNaviPlace? {
        guard let dict else { return nil }
        let name = ((dict["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let address = (dict["address"] as? String) ?? ""
        guard let lat = doubleValue(dict["lat"]), let lng = doubleValue(dict["lng"]),
              isValidKoreaCoordinate(lat: lat, lng: lng) else { return nil }
        return KakaoNaviPlace.place(name: name.isEmpty ? address : name,
                                    address: address,
                                    longitude: lng,
                                    latitude: lat)
    }

    private func isValidKoreaCoordinate(lat: Double, lng: Double) -> Bool {
        lat >= 33.0 && lat <= 39.5 && lng >= 124.0 && lng <= 132.0
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let text = raw as? String { return Double(text) }
        return nil
    }

    private static func jsonString(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    private static func jsLiteral(_ string: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [string]),
              let wrapped = String(data: data, encoding: .utf8),
              wrapped.count >= 2 else { return nil }
        return String(wrapped.dropFirst().dropLast())
    }
}

extension ClusterWebBridge: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "teslaBridge", let body = message.body as? [String: Any] else { return }
        Task { @MainActor [weak self] in
            self?.handleMessage(body)
        }
    }
}

// MARK: - WKWebView 호스트

/// 가로 주행 중 실제 카카오내비 지도(KNNaviView)가 보일 때, 지도 영역의 터치(핀치 확대·
/// 드래그 이동)를 아래 지도로 통과시키는 WKWebView.
/// - 인터랙티브 HUD(우측 상단 BLE·검색·설정 버튼)만 웹뷰가 터치를 받습니다.
/// - 검색 오버레이·설정·세로(검색) 화면에서는 기존처럼 웹뷰가 전체 터치를 받습니다.
final class ClusterPassthroughWebView: WKWebView {
    var touchState: ClusterTouchState?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let state = touchState else { return super.hitTest(point, with: event) }
        // build-20: 세로 경로 선택 화면의 실제 지도(MKMapView) — 지도 영역 터치(핀치·드래그)는
        // 웹뷰가 가로채지 않고 아래 MKMapView 로 통과시킵니다. 상단바 버튼과 시트(카드)는 웹뷰가 받습니다.
        if state.isRouteMapActive, bounds.width < bounds.height,
           state.routeMapRect.width > 0, state.routeMapRect.height > 0 {
            let insideMap = state.routeMapRect.contains(point)
            let hitsControl = state.routeMapInteractiveRects.contains { rect in
                rect.insetBy(dx: -8, dy: -8).contains(point)
            }
            if insideMap && !hitsControl {
                return nil
            }
            return super.hitTest(point, with: event)
        }
        guard state.isPassthroughActive,
              bounds.width > bounds.height else {   // 세로 화면이면 기존처럼 웹뷰가 전체 터치
            return super.hitTest(point, with: event)
        }
        // 우측 상단 버튼 등 인터랙티브 HUD 영역만 웹뷰가 터치를 받아 클릭이 동작합니다.
        let hitsInteractiveHUD = state.interactiveRects.contains { rect in
            rect.insetBy(dx: -6, dy: -6).contains(point)
        }
        if hitsInteractiveHUD {
            return super.hitTest(point, with: event)
        }
        // 나머지 지도 영역은 터치를 아래 KNNaviView 로 그대로 통과시킵니다.
        return nil
    }
}

/// 앱 번들의 cluster.html(MyNv 웹 클러스터)을 로드하는 WKWebView.
/// 배경 투명 → 뒤에 깔린 네이티브 카카오내비 지도(KNNaviView)가 비쳐 보입니다.
struct ClusterWebView: UIViewRepresentable {
    let bridge: ClusterWebBridge

    func makeCoordinator() -> Coordinator { Coordinator(bridge: bridge) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var bridge: ClusterWebBridge?

        init(bridge: ClusterWebBridge) {
            self.bridge = bridge
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor [weak self] in
                self?.bridge?.webViewDidFinishLoad(webView)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            print("[MyNv] webView didFail: \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            print("[MyNv] webView provisional didFail: \(error.localizedDescription)")
        }
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.userContentController.add(bridge, name: "teslaBridge")

        let webView = ClusterPassthroughWebView(frame: .zero, configuration: config)
        webView.touchState = bridge.touchState
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        // 가로(주행) 클러스터는 아이폰 시스템 테마(라이트 모드)와 무관하게 항상 다크 모드 고정.
        webView.overrideUserInterfaceStyle = .dark
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.isMultipleTouchEnabled = false
        webView.accessibilityIdentifier = "clusterWebView"

        bridge.attach(webView: webView)

        if let url = Bundle.main.url(forResource: "cluster", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.loadHTMLString(
                "<html><body style='margin:0;background:#000;color:#fff;font-family:-apple-system;padding:24px'>MyNv: cluster.html 리소스를 찾을 수 없습니다.</body></html>",
                baseURL: nil
            )
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
