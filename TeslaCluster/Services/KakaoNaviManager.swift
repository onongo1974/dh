import Combine
import CoreLocation
import Foundation
import MapKit
import Security
import UIKit

/// 단속카메라 표시 상태 (HUD 왼쪽 위 속도 제한 원형 배지).
struct CameraDisplayState: Equatable {
    var active: Bool = false
    var limit: Int = 0
    /// 단속 지점까지 남은 거리(m). -1 = 모름.
    var distanceM: Int = -1
    /// "단속카메라", "구간단속", "이동식 단속" 등.
    var kind: String = ""
    var variable: Bool = false
    /// SDK가 알려 준 과속 위반 상태 (KNSafety_Camera.onViolation).
    var sdkViolation: Bool = false

    static let inactive = CameraDisplayState()
}

/// KNNaviView.h에 공개된 하위 뷰(curDirView / nextDirView / bottomView)의
/// 윈도우 좌표계 프레임. (v3 클러스터에서는 내장 HUD를 숨기므로 참고·로그용으로만 유지)
struct NaviComponentFrames: Equatable {
    var curDirection: CGRect = .zero
    var nextDirection: CGRect = .zero
    var bottom: CGRect = .zero
}

/// 차선 안내 한 칸 (KNLane_LaneInfo 의 SInt8 필드를 그대로 옮긴 값).
/// turnType 은 공개 열거형이 없어 비트마스크로 추정합니다: 1=좌회전, 2=직진, 4=우회전, 8=유턴.
struct LaneGuidance: Equatable {
    var turnType: Int = 0
    var suggest: Bool = false
    var highlightType: Int = 0

    var isSuggested: Bool { suggest || highlightType > 0 }
}

/// 회전 안내(TBT)·차선 안내 상태. KNGuidance_RouteGuideDelegate → KNNaviBridge 가 채워 줍니다.
struct TurnGuideState: Equatable {
    var rgCode: Int = -1
    var distanceM: Int = -1
    var nodeName: String = ""
    var directionName: String = ""
    var roadName: String = ""
    var laneDistanceM: Int = -1
    var nextRgCode: Int = -1
    var nextNodeName: String = ""
    var nextDirectionName: String = ""
    var nextDistanceM: Int = -1
    var lanes: [LaneGuidance] = []

    var isActive: Bool { rgCode >= 0 || !lanes.isEmpty }

    /// TBT 카드에 표시할 도로/다음 회전 이름.
    /// 우선순위: 노드명(교차로·도로명) → 방면명칭 → 도로명.
    var displayName: String {
        if !nodeName.isEmpty { return nodeName }
        if !directionName.isEmpty { return directionName }
        return roadName
    }
}

/// 카카오 Native App Key 를 기기 Keychain 에만 저장합니다. (공개 저장소·앱 바이너리에 키를 넣지 않음)
enum KakaoKeyStore {
    private static let service = "com.onongo1974.teslacluster.kakaonavi"
    private static let account = "nativeAppKey"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) {
        guard let data = key.data(using: .utf8) else { return }
        delete()
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess {
            SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

/// 카카오내비 iOS UI SDK(KNSDK-UI)를 감싸는 ObservableObject.
/// - 앱 키는 기기 Keychain 에서만 읽어 KNSDK 를 동적으로 초기화
/// - 장소 검색 → 경로 안내 시작/종료
/// - 길안내 중 GPS 속도, 단속카메라 제한속도, 남은 거리/시간을 HUD 로 전달
@MainActor
final class KakaoNaviManager: NSObject, ObservableObject {

    enum SDKState: Equatable {
        case notConfigured
        case initializing
        case ready
        case routing
        case guiding
        case failed(String)

        var isGuiding: Bool { self == .guiding || self == .routing }
        var isReady: Bool { self == .ready || self == .routing || self == .guiding }
    }

    // MARK: - Published state

    @Published private(set) var sdkState: SDKState = .notConfigured
    @Published private(set) var hasStoredKey: Bool = false
    @Published private(set) var sdkVersion: String = ""
    @Published private(set) var gpsSpeedKph: Double = 0
    @Published private(set) var camera: CameraDisplayState = .inactive
    @Published private(set) var remainDistanceM: Int = 0
    @Published private(set) var remainTimeS: Int = 0
    /// 지금까지 주행한 경로 거리(m). 진행 바 계산에만 사용합니다.
    @Published private(set) var elapsedDistanceM: Int = 0
    @Published private(set) var destinationName: String?
    @Published private(set) var isGuidanceActive: Bool = false
    @Published private(set) var naviFrames = NaviComponentFrames()
    @Published private(set) var turnGuide = TurnGuideState()
    /// KNNaviView 지도 안의 카카오 "현위치로" 버튼을 찾아 숨겼는지 (웹 HUD 배터리 줄 정렬에 사용).
    @Published private(set) var nativeLocButtonHidden: Bool = false

    @Published var searchResults: [KakaoNaviPlace] = []
    @Published private(set) var isSearching: Bool = false
    @Published var searchError: String?
    @Published var guidanceError: String?

    /// 데모 모드에서 미리 보는 가상 목적지·안내 상태.
    @Published var demoGuidanceActive: Bool = true
    @Published var demoDestinationName: String = "강남역 2호선 입구"

    /// 길안내 진행률(0~1): 주행 거리 ÷ (주행 + 남은) 거리. 경로 정보가 없으면 nil.
    var etaProgress: Double? {
        let total = elapsedDistanceM + remainDistanceM
        guard total > 0 else { return nil }
        return min(1.0, max(0.0, Double(elapsedDistanceM) / Double(total)))
    }

    // MARK: - Private

    private let bridge = KakaoNaviBridge.shared()
    private let locationManager = CLLocationManager()
    weak var attachedContainer: UIView?
    private var layoutTimer: Timer?
    /// 최신 검색 요청에만 결과를 반영하기 위한 토큰. 새 검색마다 증가합니다.
    private var searchToken: Int = 0
    /// 진행 중인 Apple 지도 대체 검색. 새 검색이 시작되면 취소합니다.
    private var activeMapSearch: MKLocalSearch?

    // MARK: - Init

    override init() {
        super.init()
        bridge.delegate = self
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 5

        if let stored = KakaoKeyStore.load(), !stored.isEmpty {
            hasStoredKey = true
            sdkVersion = bridge.sdkVersion()
            initializeSDK(with: stored)
        }
    }

    /// 화면이 나타날 때 호출. 저장된 키가 있으면 위치 권한·위치 갱신을 준비합니다.
    func onAppear() {
        if hasStoredKey {
            ensureLocationUpdates()
        }
    }

    // MARK: - Key management

    func saveAppKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        KakaoKeyStore.save(trimmed)
        hasStoredKey = true
        stopGuidance()
        bridge.shutdown()
        initializeSDK(with: trimmed)
    }

    func removeAppKey() {
        stopGuidance()
        bridge.shutdown()
        KakaoKeyStore.delete()
        hasStoredKey = false
        sdkVersion = ""
        sdkState = .notConfigured
        appendLog("카카오내비 앱 키를 삭제했습니다.")
    }

    private func initializeSDK(with key: String) {
        sdkState = .initializing
        appendLog("카카오내비 SDK 인증 중…")
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.0.0"
        bridge.initialize(appKey: key, clientVersion: version) { [weak self] success, message in
            guard let self else { return }
            if success {
                self.sdkVersion = self.bridge.sdkVersion()
                let rawVersion = self.sdkVersion
                let versionText = (rawVersion.hasPrefix("v") || rawVersion.hasPrefix("V")) ? rawVersion : "v\(rawVersion)"
                self.appendLog("카카오내비 SDK 준비 완료 (\(versionText))")
                self.ensureLocationUpdates()
            } else {
                let text = message ?? "초기화에 실패했습니다."
                if case .failed = self.sdkState {
                    // bridge(didChangeState:) 가 이미 실패 상태와 메시지를 넣었습니다.
                } else {
                    self.sdkState = .failed(text)
                }
                self.appendLog("카카오내비 초기화 실패: \(text)")
            }
        }
    }

    // MARK: - Guidance control

    func search(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // 새 검색이 시작되면 이전 카카오·Apple 검색의 늦은 응답은 모두 버립니다.
        searchToken &+= 1
        let token = searchToken
        activeMapSearch?.cancel()
        activeMapSearch = nil
        guard !q.isEmpty else {
            searchResults = []
            searchError = nil
            isSearching = false
            return
        }
        searchError = nil
        isSearching = true
        bridge.search(query: q, page: 1) { [weak self] places, message in
            guard let self else { return }
            // 최신 검색 요청이 아니면 늦게 도착한 이전 검색 결과이므로 폐기합니다.
            guard self.searchToken == token else { return }
            let kakaoPlaces = places ?? []
            if !kakaoPlaces.isEmpty {
                self.isSearching = false
                self.searchResults = kakaoPlaces
                self.searchError = nil
                self.appendLog("카카오 장소 검색 \(kakaoPlaces.count)곳")
                return
            }
            // 카카오 장소 검색이 실패하거나 0건이면 Apple 지도(MKLocalSearch)로 자동 대체 검색합니다.
            if let message, !message.isEmpty {
                self.appendLog("카카오 장소 검색 실패 → Apple 지도 검색으로 전환: \(message)")
            } else {
                self.appendLog("카카오 장소 검색 0건 → Apple 지도 검색으로 전환")
            }
            self.searchWithMapKit(query: q, kakaoMessage: message, token: token)
        }
    }

    /// Apple MapKit `MKLocalSearch` 대체 장소 검색.
    /// - `KakaoNaviPlace.place(...)` 가 WGS84 → KATEC 변환을 담당하고,
    ///   경로 요청 직전에도 KakaoNaviBridge가 한 번 더 WGS84 → KATEC 변환을 보장합니다.
    private func searchWithMapKit(query: String, kakaoMessage: String?, token: Int) {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = searchRegion()
        request.resultTypes = [.pointOfInterest, .address]
        let search = MKLocalSearch(request: request)
        activeMapSearch = search
        search.start { [weak self] response, error in
            let mapItems = Array((response?.mapItems ?? []).prefix(15))
            let errorText = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self else { return }
                // 더 최신 검색이 시작됐으면 이전 검색의 늦은 응답은 버립니다.
                guard self.searchToken == token else { return }
                self.activeMapSearch = nil
                self.isSearching = false
                // Apple 지도 결과를 먼저 모은 뒤, 같은 이름(예: "스타벅스")만 여러 개면
                // 실제 도로명·동 이름으로 구분해 표시합니다. (없는 지점명을 만들어 내지 않음)
                var candidates: [(name: String, address: String, locator: String, longitude: Double, latitude: Double)] = []
                var seen = Set<String>()
                for item in mapItems {
                    let coordinate = item.placemark.coordinate
                    guard CLLocationCoordinate2DIsValid(coordinate),
                          coordinate.latitude >= 33.0, coordinate.latitude <= 39.0,
                          coordinate.longitude >= 124.0, coordinate.longitude <= 133.0 else { continue }
                    let name = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let address = Self.koreanAddress(from: item.placemark)
                    // 같은 이름·같은 주소로 중복 내려온 항목은 한 번만 표시합니다.
                    let key = "\(name.lowercased())|\(address)"
                    if !seen.insert(key).inserted { continue }
                    let locator = Self.locator(from: item.placemark)
                    candidates.append((name: name, address: address, locator: locator, longitude: coordinate.longitude, latitude: coordinate.latitude))
                }
                var nameCounts: [String: Int] = [:]
                for candidate in candidates where !candidate.name.isEmpty {
                    nameCounts[candidate.name.lowercased(), default: 0] += 1
                }
                let places: [KakaoNaviPlace] = candidates.map { candidate in
                    var displayName = candidate.name
                    if !candidate.name.isEmpty,
                       (nameCounts[candidate.name.lowercased()] ?? 0) > 1,
                       !candidate.locator.isEmpty {
                        displayName = "\(candidate.name) · \(candidate.locator)"
                    }
                    if displayName.isEmpty {
                        displayName = candidate.address.isEmpty ? "이름 없는 장소" : candidate.address
                    }
                    return KakaoNaviPlace.place(name: displayName,
                                                address: candidate.address,
                                                longitude: candidate.longitude,
                                                latitude: candidate.latitude)
                }
                if !places.isEmpty {
                    self.searchResults = places
                    self.searchError = nil
                    self.appendLog("Apple 지도 검색 결과 \(places.count)곳")
                } else {
                    self.searchResults = []
                    if let errorText { self.appendLog("Apple 지도 검색 실패: \(errorText)") }
                    if let message = kakaoMessage, !message.isEmpty {
                        self.searchError = message
                    } else {
                        self.searchError = "검색 결과가 없습니다. 다른 검색어로 시도해 보세요."
                    }
                }
            }
        }
    }

    /// 검색 영역: 현재 위치(한국 내) 우선, 없으면 대한민국 중심(서울) 기준.
    private func searchRegion() -> MKCoordinateRegion {
        if let coordinate = locationManager.location?.coordinate,
           CLLocationCoordinate2DIsValid(coordinate),
           coordinate.latitude >= 33.0, coordinate.latitude <= 39.0,
           coordinate.longitude >= 124.0, coordinate.longitude <= 133.0 {
            return MKCoordinateRegion(center: coordinate,
                                      span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
        }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.5665, longitude: 126.9780),
                                  span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
    }

    /// 검색 결과 목록의 우측 거리 표시(예: "1.2km", "850m"). 현재 위치를 모르면 nil.
    func distanceText(to place: KakaoNaviPlace) -> String? {
        guard let here = locationManager.location,
              CLLocationCoordinate2DIsValid(here.coordinate),
              place.latitude != 0 || place.longitude != 0 else { return nil }
        let target = CLLocation(latitude: place.latitude, longitude: place.longitude)
        let meters = here.distance(from: target)
        guard meters.isFinite, meters >= 0 else { return nil }
        if meters < 1000 { return "\(Int(meters.rounded()))m" }
        return String(format: "%.1fkm", meters / 1000.0)
    }

    /// MKPlacemark를 한국식 주소 문자열(시/도 구 주소 도로명 번지)로 정리합니다.
    /// "서울특별시 서울특별시 구로동", "구로동 구로동"처럼 앞에 이미 나온 토큰은 제거합니다.
    private static func koreanAddress(from placemark: MKPlacemark) -> String {
        var parts: [String] = []
        if let area = placemark.administrativeArea, !area.isEmpty { parts.append(area) }
        if let locality = placemark.locality, !locality.isEmpty { parts.append(locality) }
        if let subLocality = placemark.subLocality, !subLocality.isEmpty { parts.append(subLocality) }
        if let street = placemark.thoroughfare, !street.isEmpty {
            if let number = placemark.subThoroughfare, !number.isEmpty {
                parts.append("\(street) \(number)")
            } else {
                parts.append(street)
            }
        }
        let composed = joinedUniqueAddress(parts)
        if !composed.isEmpty { return composed }
        return joinedUniqueAddress([placemark.title ?? ""])
    }

    /// 같은 브랜드명 결과를 구분할 때만 쓰는 짧은 위치 표기(도로명+번지 우선, 없으면 동/구).
    private static func locator(from placemark: MKPlacemark) -> String {
        var parts: [String] = []
        if let street = placemark.thoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines), !street.isEmpty {
            parts.append(street)
            if let number = placemark.subThoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines), !number.isEmpty {
                parts.append(number)
            }
        } else if let sub = placemark.subLocality?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
            parts.append(sub)
        } else if let locality = placemark.locality?.trimmingCharacters(in: .whitespacesAndNewlines), !locality.isEmpty {
            parts.append(locality)
        }
        return joinedUniqueAddress(parts)
    }

    /// 공백 단위 토큰을 합치되 이미 앞에 나온 토큰은 한 번만 남깁니다.
    private static func joinedUniqueAddress(_ parts: [String]) -> String {
        var seen = Set<String>()
        var tokens: [String] = []
        for part in parts {
            for token in part.split(whereSeparator: { $0.isWhitespace }) {
                let value = String(token)
                if seen.insert(value).inserted { tokens.append(value) }
            }
        }
        return tokens.joined(separator: " ")
    }

    func clearSearch() {
        // 진행 중인 검색 응답도 무시하고 결과를 비웁니다.
        searchToken &+= 1
        activeMapSearch?.cancel()
        activeMapSearch = nil
        searchResults = []
        searchError = nil
        isSearching = false
    }

    /// 마지막으로 안내를 시작한 목적지 (경유지 추가 딥링크에서 재사용).
    private(set) var lastDestinationPlace: KakaoNaviPlace?

    func startGuidance(to place: KakaoNaviPlace, via: [KakaoNaviPlace] = [], priority: Int = 0, avoidFare: Bool = false) {
        guidanceError = nil
        ensureLocationUpdates()
        lastDestinationPlace = place
        appendLog("경로 검색: \(place.name)" + (via.isEmpty ? "" : " (경유 \(via.count)곳)"))
        bridge.startGuidance(to: place, via: via, priority: priority, avoidFare: avoidFare) { [weak self] success, message in
            guard let self else { return }
            if success {
                self.destinationName = place.name
                self.appendLog("경로 안내 시작: \(place.name)")
            } else {
                let text = message ?? "경로 안내를 시작하지 못했습니다."
                self.guidanceError = text
                self.appendLog("경로 안내 실패: \(text)")
            }
        }
    }

    func stopGuidance() {
        bridge.stopGuidance()
        resetGuidanceState(clearDestination: true)
    }

    /// 가로 주행 HUD 의 다크 "현위치로" 버튼: 지도를 현위치·안내 시점으로 되돌립니다.
    /// (숨겨 둔 카카오 원본 "현위치로" 버튼 터치 + KNNaviMapView 내부 현위치 복귀 API)
    func recenterMap() {
        appendLog("현위치로 복귀")
        bridge.recenterMap()
    }

    // MARK: - Route options (세로 경로 선택 화면 — 실제 KNSDK 경로 계산)

    /// 현재 위치 → place(·경유지)까지의 5개 경로 옵션을 실제 KNSDK 로 계산합니다.
    /// 결과: [["key": rec|fast|wide|free|hw, "distanceM": Int, "timeS": Int, "tollWon": Int], ...]
    func fetchRouteOptions(to place: KakaoNaviPlace,
                           via: [KakaoNaviPlace] = [],
                           completion: @escaping ([[String: Any]]?, String?) -> Void) {
        appendLog("경로 옵션 계산: \(place.name)" + (via.isEmpty ? "" : " (경유 \(via.count)곳)"))
        bridge.requestRouteOptions(to: place, via: via) { [weak self] options, message in
            if let self {
                if let options, !options.isEmpty {
                    self.appendLog("경로 옵션 \(options.count)개 계산 완료")
                } else {
                    self.appendLog("경로 옵션 계산 실패: \(message ?? "경로 없음")")
                }
            }
            let list = (options ?? []).compactMap { $0 as? [String: Any] }
            completion(list.isEmpty ? nil : list, message)
        }
    }

    /// 좌표 없이 이름만 있는 요청(딜링크 등)에서 첫 번째 카카오 장소를 찾습니다.
    func findFirstPlace(named name: String, completion: @escaping (KakaoNaviPlace?, String?) -> Void) {
        bridge.search(query: name, page: 1) { places, message in
            completion(places?.first, message)
        }
    }

    private func resetGuidanceState(clearDestination: Bool) {
        stopLayoutTimer()
        isGuidanceActive = false
        camera = .inactive
        gpsSpeedKph = 0
        remainDistanceM = 0
        remainTimeS = 0
        elapsedDistanceM = 0
        if turnGuide != TurnGuideState() { turnGuide = TurnGuideState() }
        if clearDestination {
            destinationName = nil
        }
    }

    // MARK: - Location

    func requestLocationAuthorization() {
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }

    private func ensureLocationUpdates() {
        requestLocationAuthorization()
        let status = locationManager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            locationManager.startUpdatingLocation()
        }
    }

    // MARK: - NaviView hosting

    /// SwiftUI UIViewRepresentable(호스트 컨테이너)에 KNNaviView 를 붙입니다.
    func attachNaviView(to container: UIView) {
        attachedContainer = container
        guard let naviView = bridge.naviView else { return }
        if naviView.superview !== container {
            naviView.removeFromSuperview()
            naviView.frame = container.bounds
            naviView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(naviView)
        }
        // 내장 HUD(파란 TBT 패널·하단 바·메뉴·속도/단속 표지)를 즉시 숨겨 지도만 남깁니다.
        bridge.hideBuiltInOverlays()
    }

    /// KNNaviView 내장 HUD가 다시 보이지 않도록 주기적으로 다시 숨깁니다.
    func enforceClusterOverlay() {
        guard let naviView = bridge.naviView, naviView.superview != nil else { return }
        bridge.hideBuiltInOverlays()
    }

    // MARK: - NaviView component layout

    private func startLayoutTimer() {
        layoutTimer?.invalidate()
        layoutTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.enforceClusterOverlay()
                self?.refreshNaviFrames()
            }
        }
    }

    private func stopLayoutTimer() {
        layoutTimer?.invalidate()
        layoutTimer = nil
        if naviFrames != NaviComponentFrames() {
            naviFrames = NaviComponentFrames()
        }
    }

    /// KNNaviView.h의 공개 속성(curDirView, nextDirView, bottomView)을 KVC로 읽어
    /// 윈도우 좌표계 프레임을 갱신합니다. (숨겨진 뷰는 제외)
    func refreshNaviFrames() {
        guard let naviView = bridge.naviView, naviView.window != nil else { return }
        var frames = NaviComponentFrames()
        if let view = naviView.value(forKey: "curDirView") as? UIView, !view.isHidden, view.alpha > 0.01 {
            frames.curDirection = view.convert(view.bounds, to: nil)
        }
        if let view = naviView.value(forKey: "nextDirView") as? UIView, !view.isHidden, view.alpha > 0.01 {
            frames.nextDirection = view.convert(view.bounds, to: nil)
        }
        if let view = naviView.value(forKey: "bottomView") as? UIView, !view.isHidden, view.alpha > 0.01 {
            frames.bottom = view.convert(view.bounds, to: nil)
        }
        if frames != naviFrames {
            naviFrames = frames
        }
    }

    // MARK: - Logging

    func appendLog(_ message: String) {
        // 차량(BLE)·카카오 로그를 하나의 시간순 배열에 모읍니다. (AppLogStore)
        AppLogStore.shared.add(message, source: .kakao)
    }
}

// MARK: - KakaoNaviBridgeDelegate

extension KakaoNaviManager: KakaoNaviBridgeDelegate {

    func bridge(didChangeState state: KakaoNaviBridgeState, message: String?) {
        switch state {
        case .idle:
            sdkState = .notConfigured
        case .initializing:
            sdkState = .initializing
        case .ready:
            sdkState = hasStoredKey ? .ready : .notConfigured
        case .routing:
            sdkState = .routing
        case .guiding:
            sdkState = .guiding
        case .failed:
            sdkState = .failed(message ?? "초기화에 실패했습니다.")
        @unknown default:
            break
        }
        if let message, !message.isEmpty, state == .failed {
            appendLog(message)
        }
    }

    func bridge(didUpdateLocationSpeed speedKph: Int) {
        gpsSpeedKph = Double(max(0, speedKph))
    }

    func bridge(didUpdateCameraInfo info: [String: Any]) {
        let active = Self.boolValue(info["active"])
        guard active else {
            if camera != .inactive { camera = .inactive }
            return
        }
        let limit = Self.intValue(info["limit"])
        let distance = Self.intValue(info["distanceM"], fallback: -1)
        let next = CameraDisplayState(
            active: limit > 0,
            limit: limit,
            distanceM: distance,
            kind: (info["kind"] as? String) ?? "단속카메라",
            variable: Self.boolValue(info["variable"]),
            sdkViolation: Self.boolValue(info["overspeed"])
        )
        if camera != next { camera = next }
    }

    func bridge(didUpdateRouteInfo info: [String: Any]) {
        let distance = max(0, Self.intValue(info["distanceM"]))
        let time = max(0, Self.intValue(info["timeS"]))
        let elapsed = max(0, Self.intValue(info["elapsedDistM"]))
        if remainDistanceM != distance { remainDistanceM = distance }
        if remainTimeS != time { remainTimeS = time }
        if elapsedDistanceM != elapsed { elapsedDistanceM = elapsed }
    }

    func bridge(didUpdateTurnGuide info: [String: Any]) {
        let rgCode = Self.intValue(info["rgCode"], fallback: -1)
        let laneDicts = (info["lanes"] as? [[String: Any]]) ?? []
        let lanes: [LaneGuidance] = laneDicts.map { dict in
            LaneGuidance(
                turnType: Self.intValue(dict["turnType"]),
                suggest: Self.intValue(dict["suggest"]) > 0,
                highlightType: Self.intValue(dict["highlightType"])
            )
        }
        let next = TurnGuideState(
            rgCode: rgCode,
            distanceM: Self.intValue(info["distanceM"], fallback: -1),
            nodeName: (info["nodeName"] as? String) ?? "",
            directionName: (info["directionName"] as? String) ?? "",
            roadName: (info["roadName"] as? String) ?? "",
            laneDistanceM: Self.intValue(info["laneDistanceM"], fallback: -1),
            nextRgCode: Self.intValue(info["nextRgCode"], fallback: -1),
            nextNodeName: (info["nextNodeName"] as? String) ?? "",
            nextDirectionName: (info["nextDirectionName"] as? String) ?? "",
            nextDistanceM: Self.intValue(info["nextDistanceM"], fallback: -1),
            lanes: lanes
        )
        if turnGuide != next { turnGuide = next }
    }

    func bridge(didAttachNaviView naviView: UIView) {
        isGuidanceActive = true
        if let container = attachedContainer {
            attachNaviView(to: container)
        }
        startLayoutTimer()
        refreshNaviFrames()
        bridge.hideBuiltInOverlays()
    }

    func bridgeDidDetachNaviView() {
        resetGuidanceState(clearDestination: true)
    }

    func bridgeDidEndGuidance() {
        resetGuidanceState(clearDestination: true)
    }

    func bridge(didChangeNativeLocButtonHidden hidden: Bool) {
        if nativeLocButtonHidden != hidden { nativeLocButtonHidden = hidden }
    }

    func bridgeNeedsLocationAuthorization() {
        ensureLocationUpdates()
    }

    func bridge(didLog message: String) {
        appendLog(message)
    }

    private static func intValue(_ value: Any?, fallback: Int = 0) -> Int {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String, let parsed = Int(string) { return parsed }
        return fallback
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }
}

// MARK: - CLLocationManagerDelegate

extension KakaoNaviManager: CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        bridge.updateFallbackStart(latitude: location.coordinate.latitude,
                                   longitude: location.coordinate.longitude)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 위치 오류는 조용히 무시 (KNSDK GPS가 우선 사용됨)
    }
}
