import Combine
import CoreLocation
import Foundation
import MapKit
import SwiftUI
import UIKit

// MARK: - 세로 경로 선택 화면: 실제 지도 모델 (build-20)

/// 세로 경로 선택 화면 위쪽에 띄우는 실제 지도(MKMapView)용 모델입니다.
/// - 그리는 좌표는 카카오 KNSDK `KNRoute.routePolylineWGS84` 가 실제로 계산한 경로 좌표뿐입니다.
///   (가짜 SVG 곡선·임의 보간 좌표를 절대 넣지 않습니다.)
/// - 경로 화면이 열려 있고 실제 좌표가 도착했을 때만 `isVisible = true` 가 됩니다.
/// - 웹뷰(cluster.html)는 `routeMapState` 메시지로 지도 영역(mapRect)과 시트 상단(sheetTop)을 알려 주고,
///   Swift(`ClusterWebBridge`)가 그 값을 이 모델에 반영합니다.
@MainActor
final class RoutePreviewMapModel: ObservableObject {

    /// 옵션 1개(key: rec|fast|wide|free|hw)의 실제 경로 좌표.
    struct RoutePath: Identifiable {
        let key: String
        let coordinates: [CLLocationCoordinate2D]
        /// build-22: 같은 경로로 합쳐진 옵션 key 들 (예: 내비추천 카드에 빠른/최단이 합쳐지면 ["rec", "fast"]).
        var mergedKeys: [String] = []
        /// build-22: 중복 경로 판정에 쓰는 KNSDK 실측 값 (거리 m · 시간 s · 통행료 원, 모르면 -1).
        var distanceM: Int = -1
        var timeS: Int = -1
        var tollWon: Int = -1

        var id: String { key }

        /// 대표 key 를 포함해 이 경로로 합쳐진 모든 옵션 key.
        var allKeys: [String] { mergedKeys.isEmpty ? [key] : mergedKeys }

        var boundsRect: MKMapRect {
            var rect = MKMapRect.null
            for coordinate in coordinates {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
            }
            return rect
        }
    }

    /// build-22: 두 경로 옵션이 사실상 같은 경로인지 판정합니다.
    /// - 거리 차 ≤ 150m && 시간 차 ≤ 60초 && 통행료 동일
    /// - cluster.html 의 isSameRouteOption() 과 같은 규칙입니다.
    static func isSameRoute(_ a: RoutePath, _ b: RoutePath) -> Bool {
        guard a.distanceM >= 0, b.distanceM >= 0, a.timeS >= 0, b.timeS >= 0 else { return false }
        let aTollKnown = a.tollWon >= 0
        let bTollKnown = b.tollWon >= 0
        if aTollKnown != bTollKnown { return false }
        if aTollKnown && a.tollWon != b.tollWon { return false }
        return abs(a.distanceM - b.distanceM) <= 150 && abs(a.timeS - b.timeS) <= 60
    }

    /// build-22: 카카오 KNSDK 가 똑같은 경로를 여러 옵션으로 돌려줄 때 하나로 합칩니다.
    /// 대표는 ROUTE_OPTION_DEFS 순서(rec → fast → wide → free → hw)에서 먼저 온 옵션이며,
    /// 합쳐진 key 들은 mergedKeys 에 남겨 select(key:) 가 어느 key 로 와도 대표 경로를 고릅니다.
    /// (지도에는 실제로 다른 경로만 그려져 중복 회색 선이 생기지 않습니다.)
    static func mergingDuplicateRoutes(_ paths: [RoutePath]) -> [RoutePath] {
        let order = ["rec", "fast", "wide", "free", "hw"]
        var ordered: [RoutePath] = []
        for key in order {
            if let path = paths.first(where: { $0.key == key }) { ordered.append(path) }
        }
        for path in paths where !order.contains(path.key) { ordered.append(path) }
        var groups: [[RoutePath]] = []
        for path in ordered {
            var matched = false
            for index in groups.indices {
                if let rep = groups[index].first, RoutePreviewMapModel.isSameRoute(rep, path) {
                    groups[index].append(path)
                    matched = true
                    break
                }
            }
            if !matched { groups.append([path]) }
        }
        return groups.map { members in
            var representative = members[0]
            representative.mergedKeys = members.map { $0.key }
            return representative
        }
    }

    /// 실제 지도 위에 그릴 옵션별 경로 (KNSDK 결과 순서: rec, fast, wide, free, hw).
    @Published private(set) var routes: [RoutePath] = []
    /// 현재 선택된 경로 key (파랑 강조).
    @Published private(set) var selectedKey: String = "rec"
    /// 지도 레이어 표시 여부.
    @Published private(set) var isVisible: Bool = false
    /// 웹뷰 좌표(포인트 = pt) 기준 시트 상단 위치. 지도가 실제로 보이는 세로 경계입니다.
    @Published private(set) var sheetTop: CGFloat = 0
    /// 웹뷰 좌표 기준 지도 위 오버레이(상단바+한 줄 요약)의 아래 끝. 지도 맞춤 상단 여백으로 씁니다.
    @Published private(set) var topInset: CGFloat = 0
    /// 지도 터치를 지도(MKMapView)로 통과시킬 영역 (웹뷰 포인트 좌표).
    @Published private(set) var mapRect: CGRect = .zero
    /// 지도 위에서 웹뷰가 직접 터치를 받아야 하는 버튼(상단바) 영역.
    @Published private(set) var interactiveRects: [CGRect] = []
    /// 웹뷰가 보낸 "경로 화면이 열려 있다"는 의도.
    private(set) var screenWantsMap: Bool = false
    private(set) var destinationName: String = ""
    private(set) var destinationCoordinate: CLLocationCoordinate2D?
    private(set) var viaCoordinate: CLLocationCoordinate2D?
    /// 경로·선택·레이아웃이 바뀔 때마다 증가 → UIViewRepresentable 이 갱신을 감지합니다.
    @Published private(set) var revision: Int = 0

    var hasRoutes: Bool { !routes.isEmpty }

    /// 웹뷰가 보낸 지도 영역·시트 위치 반영.
    func setScreen(visible: Bool, mapRect: CGRect, interactiveRects: [CGRect], sheetTop: CGFloat, topInset: CGFloat) {
        screenWantsMap = visible
        self.mapRect = mapRect
        self.interactiveRects = interactiveRects
        let clampedSheet = max(0, sheetTop)
        let clampedTop = max(0, topInset)
        let geometryChanged = abs(clampedSheet - self.sheetTop) > 2 || abs(clampedTop - self.topInset) > 2
        self.sheetTop = clampedSheet
        self.topInset = clampedTop
        updateVisibility(refit: geometryChanged)
    }

    /// KNSDK 가 실제로 계산한 옵션(거리·시간·통행료·실제 polyline)을 반영합니다.
    /// build-22: 거리·시간·통행료가 사실상 같은 중복 경로는 하나로 합쳐 지도에 실제로 다른 경로만 그립니다.
    func setRoutes(_ routes: [RoutePath],
                   selectedKey: String?,
                   destinationName: String?,
                   destination: CLLocationCoordinate2D?,
                   via: CLLocationCoordinate2D?) {
        self.routes = RoutePreviewMapModel.mergingDuplicateRoutes(routes.filter { $0.coordinates.count >= 2 })
        if let selectedKey, let resolved = self.routes.first(where: { $0.allKeys.contains(selectedKey) }) {
            self.selectedKey = resolved.key
        } else if !self.routes.contains(where: { $0.key == self.selectedKey }), let first = self.routes.first {
            self.selectedKey = first.key
        }
        self.destinationName = destinationName ?? ""
        self.destinationCoordinate = destination
        self.viaCoordinate = via
        updateVisibility(refit: true)
    }

    /// 카드를 탭해 선택 경로를 바꾸면 파랑 강조·맞춤을 갱신합니다. (모델이 실제 좌표를 가질 때만)
    /// build-22: 병합 카드에서 합쳐진 옵션 key 가 넘어와도 대표 경로로 바꿔 선택합니다.
    func select(key: String) {
        guard let path = routes.first(where: { $0.allKeys.contains(key) }) else { return }
        guard selectedKey != path.key else { return }
        selectedKey = path.key
        revision += 1
    }

    /// 새 목적지의 경로 옵션을 계산하기 전에 이전 경로를 지웁니다.
    func clear() {
        let hadRoutes = !routes.isEmpty
        routes = []
        destinationName = ""
        destinationCoordinate = nil
        viaCoordinate = nil
        let wasVisible = isVisible
        updateVisibility(refit: false)
        if hadRoutes || wasVisible { revision += 1 }
    }

    /// 경로 화면을 벗어날 때(검색으로 돌아감·가로 전환·길안내 시작) 지도를 숨깁니다.
    func hide() {
        screenWantsMap = false
        updateVisibility(refit: false)
    }

    /// 모든 상태 초기화 (웹뷰 재연결 등).
    func reset() {
        routes = []
        selectedKey = "rec"
        destinationName = ""
        destinationCoordinate = nil
        viaCoordinate = nil
        screenWantsMap = false
        sheetTop = 0
        topInset = 0
        mapRect = .zero
        interactiveRects = []
        if isVisible { isVisible = false }
        revision += 1
    }

    private func updateVisibility(refit: Bool) {
        let visible = screenWantsMap && !routes.isEmpty
        var changed = false
        if visible != isVisible {
            isVisible = visible
            changed = true
        }
        if refit || changed { revision += 1 }
    }
}

// MARK: - 실제 지도 (MKMapView, 다크)

/// 세로 경로 선택 화면 뒤에 깔리는 실제 지도.
/// - 다크 모드 고정(`overrideUserInterfaceStyle = .dark`), 관심 지점(POI) 라벨은 끕니다.
/// - 선택된 경로는 파랑(#3b82f6), 나머지 경로는 회색으로 실제 좌표(polyline)를 그립니다.
/// - 출발·경유·도착 핀을 올리고 `setVisibleMapRect` 로 지도 위에 보이는 영역(시트 위 ~56%)에 맞춥니다.
/// - 웹뷰(`ClusterPassthroughWebView.hitTest`)가 지도 영역 터치를 이 MKMapView 로 통과시켜
///   두 손가락 확대·드래그 이동이 그대로 동작합니다.
struct RoutePreviewMapView: UIViewRepresentable {
    @ObservedObject var model: RoutePreviewMapModel

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.isOpaque = true
        mapView.backgroundColor = UIColor(red: 0.043, green: 0.059, blue: 0.090, alpha: 1.0)
        // 가로/세로 시스템 테마와 무관하게 항상 다크 지도
        mapView.overrideUserInterfaceStyle = .dark
        mapView.isUserInteractionEnabled = true
        mapView.isZoomEnabled = true
        mapView.isScrollEnabled = true
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.showsUserLocation = false
        mapView.isHidden = !model.isVisible
        mapView.alpha = model.isVisible ? 1 : 0
        mapView.pointOfInterestFilter = .excludingAll
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        mapView.preferredConfiguration = configuration
        context.coordinator.lastRevision = -1
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let visible = model.isVisible
        if mapView.isHidden == visible {
            mapView.isHidden = !visible
        }
        let targetAlpha: CGFloat = visible ? 1 : 0
        if abs(mapView.alpha - targetAlpha) > 0.01 {
            mapView.alpha = targetAlpha
        }
        guard context.coordinator.lastRevision != model.revision else { return }
        context.coordinator.lastRevision = model.revision
        context.coordinator.rebuild(mapView: mapView, model: model)
    }

    // MARK: Coordinator (MKMapViewDelegate)

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastRevision: Int = -1
        private var selectedLine: MKPolyline?

        func rebuild(mapView: MKMapView, model: RoutePreviewMapModel) {
            mapView.removeOverlays(mapView.overlays)
            mapView.removeAnnotations(mapView.annotations)
            selectedLine = nil

            guard model.isVisible, !model.routes.isEmpty else { return }

            // 선택되지 않은 경로(회색)를 먼저, 선택 경로(파랑)를 마지막에 추가해 파랑 선이 위에 오게 합니다.
            let others = model.routes.filter { $0.key != model.selectedKey }
            let selected = model.routes.filter { $0.key == model.selectedKey }
            for path in others + selected {
                var coordinates = path.coordinates
                let line = MKPolyline(coordinates: &coordinates, count: coordinates.count)
                if path.key == model.selectedKey { selectedLine = line }
                mapView.addOverlay(line, level: .aboveRoads)
            }

            // 출발·경유·도착 핀 (실제 경로 좌표의 첫 점·마지막 점과 목적지 좌표만 사용)
            let selectedCoords = selected.first?.coordinates ?? model.routes.first?.coordinates ?? []
            if let start = selectedCoords.first {
                mapView.addAnnotation(RoutePreviewPin(coordinate: start, kind: .start, title: "출발"))
            }
            if let via = model.viaCoordinate {
                mapView.addAnnotation(RoutePreviewPin(coordinate: via, kind: .via, title: "경유"))
            }
            if let destination = model.destinationCoordinate ?? selectedCoords.last {
                mapView.addAnnotation(RoutePreviewPin(coordinate: destination,
                                                      kind: .destination,
                                                      title: model.destinationName.isEmpty ? "도착" : model.destinationName))
            }

            fit(mapView: mapView, coordinates: selectedCoords, model: model, animated: false)
        }

        private func fit(mapView: MKMapView, coordinates: [CLLocationCoordinate2D], model: RoutePreviewMapModel, animated: Bool) {
            guard !coordinates.isEmpty else { return }
            var rect = MKMapRect.null
            for coordinate in coordinates {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
            }
            guard !rect.isNull, !rect.isEmpty else { return }

            let bounds = mapView.bounds
            guard bounds.width > 20, bounds.height > 40 else {
                // 아직 레이아웃 전이면 다음 런루프에 한 번 더 맞춥니다.
                DispatchQueue.main.async { [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.fit(mapView: mapView, coordinates: coordinates, model: model, animated: false)
                }
                return
            }
            let height = bounds.height
            let sheet = model.sheetTop > 0 ? model.sheetTop : height * 0.56
            // 상단: 상단바 + 한 줄 요약 카드 아래부터, 하단: 시트에 가리지 않는 영역까지
            let topPad = max(96, min(model.topInset + 12, height * 0.32))
            var bottomPad = max(24, height - sheet + 12)
            let minimumVisibleHeight: CGFloat = 120
            if height - topPad - bottomPad < minimumVisibleHeight {
                bottomPad = max(24, height - topPad - minimumVisibleHeight)
            }
            let sidePad: CGFloat = 26
            let padding = UIEdgeInsets(top: topPad, left: sidePad, bottom: bottomPad, right: sidePad)
            mapView.setVisibleMapRect(rect, edgePadding: padding, animated: animated)
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            if let selectedLine, polyline === selectedLine {
                // 선택 경로: 파랑(#3b82f6) 강조
                renderer.strokeColor = UIColor(red: 0.231, green: 0.510, blue: 0.965, alpha: 1.0)
                renderer.lineWidth = 6.0
                renderer.alpha = 1.0
            } else {
                // 나머지 경로: 회색
                renderer.strokeColor = UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)
                renderer.lineWidth = 4.0
                renderer.alpha = 0.58
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? RoutePreviewPin else { return nil }
            let identifier = "mynvRoutePreviewPin"
            let marker = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: identifier)
            marker.annotation = pin
            marker.canShowCallout = false
            marker.displayPriority = .required
            switch pin.kind {
            case .start:
                marker.markerTintColor = UIColor.systemBlue
                marker.glyphImage = UIImage(systemName: "location.fill")
            case .via:
                marker.markerTintColor = UIColor.systemOrange
                marker.glyphImage = UIImage(systemName: "arrow.triangle.turn.up.right.diamond.fill")
            case .destination:
                marker.markerTintColor = UIColor.systemRed
                marker.glyphImage = UIImage(systemName: "flag.fill")
            }
            return marker
        }
    }
}

/// 경로 미리보기 지도 위 출발·경유·도착 핀.
final class RoutePreviewPin: NSObject, MKAnnotation {
    enum Kind {
        case start
        case via
        case destination
    }

    let kind: Kind
    let coordinate: CLLocationCoordinate2D
    let title: String?

    init(coordinate: CLLocationCoordinate2D, kind: Kind, title: String) {
        self.coordinate = coordinate
        self.kind = kind
        self.title = title
        super.init()
    }
}
