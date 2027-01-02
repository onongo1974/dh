# MyNv (TeslaCluster) 🚘🧭

> 앱 표시 이름은 **MyNv** 입니다. (번들 ID `com.onongo1974.teslacluster` · Keychain · BLE 카드키 페어링 기록은 v3 이하와 동일하게 유지)

Tesla(2026 Model Y Juniper 포함, 차량 SW 2024.38 이상)와 **iPhone이 블루투스(BLE)로 직접 통신**해 실시간 계기판 정보를 읽고 간단한 차량 제어를 할 수 있으며, **카카오내비 iOS 길찾기 UI SDK(KNSDK-UI)** 로 화면 전체를 채우는 내비 지도 위에 원하는 HUD 배치를 올리는 순수 SwiftUI iOS 앱입니다. Tesla Fleet API·유료 서버 없이 차량과 폰 사이에서만 동작하고, 지도·길안내만 카카오모빌리티 서버를 이용합니다.

> 개인 사용 목적의 비공식 앱이며 Tesla, Inc. 및 카카오모빌리티와 제휴·승인 관계가 없습니다.

## v4.0.0 하이브리드 구성 (Swift BLE + WKWebView `cluster.html` + MyNv)

- **화면**: 앱 번들의 `cluster.html`을 투명 `WKWebView`로 띄우고, 그 뒤에 네이티브 카카오내비 지도(`KNNaviView`)를 깔아요. 데모 모드·길안내 전에는 HTML 내장 목업 지도가 보입니다.
- **가로(주행)**: BLE 속도계(80% 컴팩트) · 단속속도 표지판(과속 시 빨간 펄스) · 전비(km/kWh) · 재생 음악(시스템 Now Playing, 제목/가수) · 공기압 경고(35 psi 미만) · 배터리/주행거리 · TBT 카드 · 하단 차선 안내.
- **세로(검색)**: 실제 장소 검색(KNSDK `reqPoiText` → Apple 지도 대체 검색) → 장소 선택 시 5개 경로 카드 시트(`+` 로 경유지 추가, 선택한 경로 옵션은 KNSDK `KNRoutePriority`/유료도로 회피로 반영) → `↱` 누르면 가로 계기판으로 돌아가 실제 길안내 시작.
- **방향 전환**: 세로/가로 버튼과 기기 회전 모두 지원(Info.plist 세로+가로).
- **딥링크**: `teslacluster://nav?dest=...&dlat=...&dlng=...[&via=...&vlat=...&vlng=...]`, `teslacluster://addvia?name=...&lat=...&lng=...` — `mynv://` 스킴도 동일하게 동작.
- **브리지 API**: Swift → JS `window.TeslaCluster.update(...)` 등, JS → Swift `window.webkit.messageHandlers.teslaBridge.postMessage({type: ...})`.
- **설정 진입**: 가로 우측 상단 ⚙️ → SwiftUI 설정(페어링·VIN·카카오 키·차량 제어·HUD 모드·방향·로그).

## v3 화면 구성 (전체 화면 카카오내비 지도 + 왼쪽 다크 글래스 클러스터)

- **지도**: 화면 전체를 카카오내비 지도(`KNNaviView`)로 채웁니다. 카카오내비 내장 HUD(파란 TBT 패널·하단 상태바·메뉴·속도/단속 표지 등)는 숨기고 **노란 경로선·자차·지도 이동/확대**만 남깁니다. (데모 모드·길안내 전에는 가상 지도)
- **왼쪽 페이드 패널**: 검정 → 투명 가로 그라디언트(화면 폭의 약 34%) 위에 클러스터를 얹습니다.
- **왼쪽 위 상태 바**: 현재 시간(`오후 2:13`, 1초마다 갱신) · 외기 온도(`2°C`, 없으면 `--°C`) · 자동차 아이콘 + 실내 온도(`17°`, 없으면 `--°`)
- **원형 속도계** (80% 컴팩트 · 왼쪽 끝에 바짝 · 세로 가운데):
  - 얇은 회색 링 + 은은한 눈금, 큰 흰 숫자 속도 + `km/h`
  - 왼쪽 `REGEN` 초록 호(회생제동 `-powerKw / 65kW`), 오른쪽 `POWER` 파랑 그라디언트 호(구동 `powerKw / 200kW`)
  - 아래쪽 `P R N D` 캡슐 — 현재 기어를 파란 알약으로 강조
  - 제한속도 초과 시 속도 숫자가 붉게 표시
- **배터리 알약** (게이지 아래): 초록 배터리 아이콘 + `78% · 390 km` (차량 미연결 시 `--%`)
- **TBT 카드** (지도 영역 왼쪽 위): 회전 화살표 + 남은 거리(`320 m`) + 도로/다음 회전 이름(`영동대로`). 실제 길안내 중에는 `KNGuidance_RouteGuideDelegate`의 `curDirection`(회전코드·노드명·방면명칭·경로상 거리)으로 갱신됩니다. 데모 모드에서는 `320 m / 영동대로` 샘플을 표시
- **단속카메라 배지**: 실제 길안내 중 안전운전 정보(`KNGuide_Safety` → `KNSafety_Camera`)가 있을 때만 TBT 카드 아래에 표시(제한속도 원형 표지 + 종류·남은 거리)
- **하단 차선 안내 알약**: `450m` + 차선 화살표(추천 차선은 하늘색). 실제 길안내 중에는 `KNGuide_Route.lane`(KNLane)으로 갱신되고, 데모에서는 샘플 차선을 표시
- **오른쪽 위**: `● BLE | 데모/GPS/모델 Y` 알약 + ⚙️ 설정 버튼 (설정 시트에서 카카오 앱 키·목적지 검색·길안내 종료·데모 모드·차량 연결·BLE 키 등록·차량 원터치 제어·로그를 모두 처리)
- **데모 모드** — 카카오 앱 키·차량 없이도 즉시 동작: 가상 지도 + 실시간 속도·기어·회생제동/출력 호·배터리 알약 + 샘플 TBT·차선 안내

## 주요 기능

- **전체 화면 카카오내비 지도·길안내**
  - 목적지 장소 검색 → 현재 위치(GPS)에서 경로 생성 → `KNNaviView` 전체 화면 안내(카카오내비 UI: 회전 안내, 남은 거리/시간, 음성 안내)
  - 길안내 중 GPS 속도·단속카메라(과속/구간단속/이동식) 제한속도·남은 거리/시간을 HUD로 전달
  - 전기차(테슬라 모델 Y) 기준 경로 설정(`KNCarType_1`, `KNCarFuel_Electric`)
- **Tesla BLE 계기판 (v1 기능 유지)**
  - 차량 VIN(17자리), P-256 BLE 키 생성·Keychain 보관, 차량에 키 등록(`addKey`)
  - 속도·기어·출력/회생제동·배터리·주행가능거리·타이어 공기압·문/트렁크/프렁크/충전구 상태
  - **build-23 (v4.0.10) VCSEC 세션 핸드쉐이크 수정·진단 보강**: ① 차량 VCSEC 가 세션 정보 대신 거부/오류 응답(`signedMessageStatus.signedMessageFault`, `SessionInfo.status=KEY_NOT_ON_WHITELIST` 등)을 주면 build-22까지는 그 응답을 조용히 버리고 15초를 기다렸습니다. 이제 공식 Go 클라이언트(`protocol.GetError`)처럼 **재시도해도 안 되는 fault 는 즉시 `keyNotPaired`/`protocolFault` 로 종료**하고 한글 안내(키 미승인 시 `addKey` 안내)를 띄우며, 일시 오류(fault 1·2·5·6·11·15·17·20)만 재시도합니다(`Vendor/TeslaBLEKeyKit/Sources/TeslaBLEKeyKit/TeslaDispatcher.swift`). ② 핸드쉐이크 중 받은 **모든 응답**을 `로그 복사`에 남기도록 `payload` 종류·바이트수, `sigType`, `opStatus`, `fault`, `requestUuid`/주소 길이, `sessionInfo_tag` 유무, 원본 첫 96바이트를 **error 수준**으로 기록하고(같은 응답 도배는 첫 3회+5회마다만), `SessionInfo` protobuf 파싱·`status`·HMAC 불일치·ECDH 실패 이유를 상세 로그로 남깁니다(`TeslaSession.swift`). ③ 응답에 `request_uuid` 에코가 없으면 우리가 보낸 요청 uuid를 challenge 로 검증하도록 보완(`ResponseReceiver.requestUUID`)하고, 응답 후에는 Go 처럼 `retryInterval` 동안 세션 준비를 기다린 뒤 재요청합니다. ④ 앱 로그 필터(`VehicleController.ingestLibraryLog`)가 메시지 앞부분까지 유지하고 `payload`·`fault`·`handshake`·`tag` 등 핵심 키워드를 통과시킵니다. 버전 `4.0.10` / 빌드 `16`.
  - **build-22 (v4.0.9) 중복 경로 합치기·세로 최근 목적지 저장·현위치로 깜빡임 제거·새 앱 아이콘**: ① 카카오 KNSDK 가 장거리 고속도로 등에서 똑같은 경로를 여러 옵션으로 돌려줄 때(예: `내비추천`=`빠른/최단`, `큰길 우선`=`고속도로 우선`) **거리 차 ≤ 150m · 시간 차 ≤ 60초 · 통행료 동일** 인 옵션을 하나의 카드로 합칩니다(`내비추천 · 빠른 길`, `큰길 우선 · 고속도로`). 대표 `key` 는 순서상 첫 옵션(`rec → fast → wide → free → hw`)을 유지해 `↱` 길안내가 그대로 실제 KNSDK 옵션으로 넘어가고, 실제 지도(`RoutePreviewMapView.swift` `mergingDuplicateRoutes`)도 같은 규칙으로 중복 경로를 빼고 다른 경로만 그립니다. 카드가 3개 이하로 합쳐지면(`few-routes`) 시트가 내용 높이만큼만 차서 지도가 더 넓어지고, 접어도 손잡이+카드 2개는 남습니다. ② 세로 검색에서 목적지를 골라도 최근 목적지(`tc_recents_v1`)에 저장되지 않던 버그를 고쳐 `saveRecentItem()` 하나로 가로 검색(`selectDestination`)·세로 검색(`handlePortraitPick`, 경유지는 제외)·`↱` 길안내 실행 시 모두 맨 위에 저장합니다(같은 id 또는 정규화한 `이름|주소` 기준 중복 제거, 최대 15개). ③ 카카오내비가 지도 드래그 시 `curPosBtn.isHidden = NO` 로 다시 켜도 하얀 `현위치로` 버튼이 깜빡이지 않도록 `hideNativeCurrentLocationButtonsInView` 가 `hidden` 과 함께 `alpha = 0.0` · `userInteractionEnabled = NO` 를 걸어 두며, 다크 `⊕ 현위치로` 버튼의 `recenterMap`(`sendActionsForControlEvents:` + `goToCurPos`/`mapStateNone`)은 그대로 동작합니다. ④ 최종 확정된 **2줄 대칭형 `MY / NV` 다크 블랙 앱 아이콘**(`mynv-sym-dark.png`, 1024×1024 RGB)을 `AppIcon.appiconset/AppIcon-1024.png` 로 적용했습니다.
  - **build-20 (v4.0.8) 세로 실제 지도·컴팩트 5카드·GPU 시트 드래그·카카오 요약 카드 숨김**: ① 세로 경로 선택 화면 위쪽 ~56%에 **실제 지도(`MKMapView`, 다크 모드)** 를 띄웁니다. `KakaoNaviBridge` 가 KNSDK `KNRoute.routePolylineWGS84` 에서 뽑은 **실제 경로 좌표([[lat, lng], 최대 140점 샘플])** 를 옵션별로 넘겨, 선택 경로는 파랑(#3b82f6, 6pt)·나머지 경로는 회색(4pt)으로 그리고 출발·경유·도착 핀을 올린 뒤 `setVisibleMapRect(edgePadding:)` 로 시트 위 가시 영역에 자동 맞춥니다(`RoutePreviewMapView.swift`, DashboardView ZStack 의 웹뷰 바로 아래 레이어, 다크 `overrideUserInterfaceStyle = .dark`). 지도 영역 터치(핀치·드래그)는 `ClusterPassthroughWebView.hitTest` 가 `routeMapState` 의 `mapRect` 로 통과시키고, 상단바 버튼과 시트는 웹뷰가 받습니다. 실제 좌표가 도착해야만 `setNativeRouteMap(true)` 로 웹뷰 배경을 투명(`body.native-route-map`)으로 비우므로 **가짜 SVG 곡선·가짜 지도는 없습니다**. ② 요약 카드(`.p-route-apphead`)는 지도 위 슬림 한 줄(상단바 아래 56px, 선택 옵션·시간·거리·EV 통행료)로 줄이고, 시트는 화면 아래 40%(+홈 인디케이터 safe-area)에 **컴팩트 카드 5개(카드당 약 57pt, min-height 54pt, ↱ 38×38)** 가 스크롤 없이 들어갑니다. ③ 시트 드래그는 `height` 애니메이션 대신 **GPU `transform: translate3d(0, Ypx, 0)`**(`will-change: transform`, 드래그 중 `transition: none`)로 손가락을 1:1 추적하고, 손을 놓으면 **이동 거리+속도(px/ms)** 로 접힘/펼침을 정해 `0.34s cubic-bezier(0.22,1,0.36,1)` 로 스냅합니다. 드래그 터치 영역은 손잡이+`실시간` 탭 줄 전체(`#pSheetGrab`, min-height 44px, `touch-action: none`)이고 손잡이 바는 44×5px `#64748b`, 접힘 시 보이는 시트는 화면의 약 26%(카드 약 2개 반)이며 `#pRouteCards` 하단 `padding-bottom` 을 스냅 오프셋(≈163px)만큼 보정해 마지막 카드까지 스크롤됩니다. ④ 가로 주행 화면 우하단에 반쯤 잘려 보이던 흰색 카카오 경로 요약/비교 카드(`16분 · 9.5km · 3,100원`)는 `hideBuiltInOverlays` 가 KNSDK 내장 클래스(`KNDestInfoView`·`KNDestInfoCellView`·`KNMultiRouteView`·`KNRouteChangeView`)와 "분+km+원" 텍스트 소형 카드 휴리스틱으로만 숨기고, 지도·마커·3D 버튼·경로선은 건드리지 않습니다.
  - **build-19 (v4.0.7) 현위치로 버튼·EV 통행료 20% 할인·5개 카드 기본 펼침**: ① 가로 주행 화면 우측 상단 BLE·검색·설정 알약 바로 왼쪽에 다크 **`현위치로`(조준점) 버튼**을 추가했습니다. 카카오 기본 버튼은 지도에서 숨긴 채로 두고(배터리 줄과 겹침 없음) `barRect` 터치 영역에 새 버튼을 포함했으며, 클릭 시 JS `recenterMap` → Swift `KakaoNaviManager.recenterMap()` → `KakaoNaviBridge.recenterMap` 이 숨겨 둔 카카오 원본 `현위치로` 버튼에 `sendActionsForControlEvents:UIControlEventTouchUpInside` 를 보내고, KNSDK 1.12.22 바이너리에서 확인한 `KNNaviMapView` 내부 API(`goToCurPos`, `mapStateNone`)도 함께 호출해 지도를 현위치·안내 시점으로 확실히 되돌립니다. ② 세로 경로 선택 카드·요약 헤더의 통행료는 2027년 유료도로법 시행령 **전기차 20% 감면**(2028년 종료 예정)을 자동 적용해 `Math.round(tollWon × 0.8 / 100) × 100`원 → **`EV 9,600원`** 처럼 표시합니다(0원은 `무료`, 미제공은 `확인 불가`). ③ 세로 경로 선택 화면은 요약 카드 바로 아래에서 시트가 이어지고 남는 세로 공간을 5개 카드가 나눠 채워 `내비추천 · 빠른/최단 · 큰길 우선 · 무료도로 · 고속도로 우선` 이 스크롤 없이 한눈에 모두 보입니다(가운데 빈 공간 제거, 손잡이를 내리면 기존처럼 하단 38% + 내부 스크롤).
  - **build-18 (v4.0.6) 가짜 목업 제거·실데이터 연동**: ① 세로 경로 선택 화면의 가짜 직선거리 계산(`baseKm × 1.95`)·고정 통행료(`1,000원`·`1,800원`·`1,200원`·`1,500원`·`무료`)을 완전히 지웠습니다. 목적지를 고르면 `KakaoNaviBridge.requestRouteOptions(to:via:completion:)` 가 같은 `KNTrip`으로 `KNRoutePriority`(추천·시간·큰길·거리+유료도로 회피·고속도로) 5개 옵션을 순차 요청해 `KNRoute.totalDist`(`m`)·`totalTime`(`s`)·`totalCost`(`원`)를 `window.TeslaCluster.setRouteOptions` 로 전달하고 카드에 표시합니다(응답 전 `계산 중…`, 0원은 `무료`, 통행료 미제공 시 `확인 불가`). `↱` 는 선택한 바로 그 옵션으로 `KNNaviView` 길안내를 시작합니다. ② 앱 모드 세로 경로 선택의 가짜 파란 경로 곡선 SVG·데모 말풍선은 숨기고 출발→목적지 실측 요약 헤더로 대체했습니다. 하단 시트(`.p-route-sheet`)는 고정 68% 높이 대신 내용 높이(`height: auto`, 최대 74%)에 맞춰 5번째 카드 아래 검은 여백을 없앴고, 미지원 `어린이 안심` 탭은 앱 모드에서 숨깁니다(`+` 경유지는 실제 KNSDK 경유지로 연동). ③ 가로 주행 겹침 수정: 카카오 지도 좌하단 `현위치로` 버튼은 공개 숨김 옵션이 없어 라벨 문구로 찾아 숨기고(숨기면 `native-loc-hidden` 으로 배터리 줄 정렬 복귀, 못 숨기면 `X<189pt` 안쪽 폴백 배치), ETA 카드는 `right: max(106px, safe-area+48px)` 로 왼쪽으로 옮겨 우하단 `3D` 버튼과 분리하며 차선 알약도 `left: 324px` 로 분리합니다. ④ 가로 `재생 음악` 기본값(악뮤)·세로 배너 기본 문구(`450m · 스타벅스…`)를 비우고, 시스템 Now Playing 이 실제 재생 중(`playbackRate > 0`)일 때만 곡명을 표시하며, `MPMusicPlayerController.systemMusicPlayer` 는 미디어 보관함 권한이 이미 허용된 경우에만 보조 확인합니다(권한 요청 없음·미재생 시 숨김). ⑤ ETA 카드 진행 바는 실제 길안내에서 데모 빨강·노랑 패턴 없이 단색 파랑만 유지합니다.
  - **build-16 (v4.0.5) 즐겨찾기 ID 충돌·검색 필터·지도 터치 수정**: ① 즐겨찾기·최근 목적지 ID 를 검색 순번(`r-0`, `r-1` …) 대신 장소의 정규화한 `이름|주소` 로 만든 SHA-256 앞 16자리(`k-…`, Swift `ClusterWebView.stablePlaceId` ↔ JS `stableIdFor` 동일 규칙)로 바꿨고, 구버전 `tc_favs_v1`/`tc_recents_v1` 의 `r-N` ID 는 로드할 때 자동 이전하며 `isFav`/`toggleFav` 는 ID 가 달라도 이름·주소가 같은 장소를 정확히 비교합니다. ② 앱 모드에서 `"메가커피"` 검색 시 카카오가 돌려준 `"메가MGC커피 …"` 를 프론트 문자열 필터(`.filter`)로 다시 걸러 지우던 버그를 고쳐, 카카오 검색 결과(`remotePlaces`)를 그대로 전부 표시합니다(필터는 오프라인 데모 `SAMPLE_PLACES` 에만 사용). ③ 가로 주행 중 실제 카카오내비 지도(`KNNaviView`)가 보일 때 `ClusterPassthroughWebView.hitTest` 가 우측 상단 BLE·검색·설정 버튼 영역(`hudTouchState.barRect`)만 웹뷰로 받고 나머지 지도 영역은 `nil` 을 반환해 두 손가락 확대·드래그 이동이 아래 지도로 통과합니다(검색 오버레이·설정·세로 화면은 기존처럼 웹뷰가 전체 터치). ④ 세로 검색 화면은 즐겨찾기 섹션을 항상 펼치지 않고, 글씨만 있는 `즐겨찾기` 칩(`data-cat="__fav__"`)을 눌렀을 때만 즐겨찾기 목록을 보여 줍니다. 기본 상태에는 `최근 목적지` 를 바로 보여 주고, 검색어 입력 중(`q.length > 0`)에는 즐겨찾기 섹션을 숨기고 검색창·칩 바로 아래에 `검색 결과` 만 표시해 키보드에 가리지 않게 했습니다.
  - **build-14 (v4.0.4) 카카오 장소 검색·로그·세로 화면 개편**: KNSDK `reqPoiText`(`api/v1/poi-search`) 응답의 실제 장소 배열은 `place_result.places` 인데 build-13 은 `poi_list` 만 찾아 0건으로 처리했습니다. `place_result.places`(및 `address_result`, JSON 문자열·중첩 변형)를 파싱해 카카오 지점명이 그대로 나오게 고쳤고, 검색 입력은 350ms 디바운스 + 한글 조합/1글자 자모 자동 호출 억제 + 엔터·칩 즉시 검색으로 바꿨으며 최신 요청 토큰으로 늦은 응답을 폐기합니다. 차량(BLE)·카카오 로그는 `AppLogStore` 한 배열에 `Date` 와 함께 모아 설정 화면 표시와 `로그 복사` 모두 시간순으로 정렬하고, SDK 버전 로그의 `vv` 중복을 고쳤습니다. 세로 검색 화면은 다크 iOS 내비 스타일(`#0B0F17`/`#141B27`)로 전면 개편해 알약형 검색바(돋보기 아이콘 없음)·글씨만 있는 카테고리 칩 5개·아이콘 배지/`›`가 있는 인셋 그룹 리스트·파란 강조의 경로 미리보기 시트로 바꿨고, 세로 화면의 차량 제어(잠금·트렁크·프렁크·공조)와 가로 전환 버튼은 제거했습니다(기기 회전·`↱` 길안내 실행은 유지).
  - **build-13 (v4.0.3) BLE 수신 진단·수정**: 연결·보안 세션은 순수 읽기 전용(차량 깨우기 신호 없음), 차량 상태는 한 번에 하나씩 개별 요청(`DRIVE` 1초 · `CHARGE` 10초 · `CLIMATE`/`CLOSURES`/`TIRE` 15초)해 응답 크기 초과(fault 25)를 피하고, 단계별 소요 시간(ms)·카테고리별 성공/실패를 로그로 남깁니다. 설정 화면의 **로그 복사** 버튼으로 전체 로그를 공유할 수 있습니다.
  - 원터치 제어: 잠금/해제, 트렁크, 프렁크, 공조
  - **데모 모드**: 차량 없이 가상 주행으로 화면 테스트
- **사용 라이브러리**
  - [`misakatao/TeslaBLEKeyKit`](https://github.com/misakatao/TeslaBLEKeyKit) (Swift 5.9, iOS 16+) — build-13부터 `Vendor/TeslaBLEKeyKit`에 벤더링한 사본에 BLE 프레임/수신 수정 + build-23 VCSEC 세션 fault 처리·진단 로그 보강 적용 (`Vendor/TeslaBLEKeyKit/PATCHES.md`)
  - [`kakaomob/KNSDK-UI`](https://github.com/kakaomob/KNSDK-UI) `v1.12.22` — SPM 제품 이름 `KNSDK` (iOS 15+, Objective-C SDK → 브리징 헤더로 연동)

## 카카오내비 앱 키 설정 (중요 · 공개 저장소 보안)

`onongo1974/dh` 저장소는 **공개 저장소**이므로 카카오 네이티브 앱 키를 코드·저장소에 **절대 넣지 않습니다**. 키는 사용자가 iPhone 안에서 직접 입력합니다.

1. [카카오디벨로퍼스](https://developers.kakao.com) → 내 애플리케이션 → 앱 선택 → **플랫폼 키** → **네이티브 앱 키** 복사
   - 같은 화면의 (iOS) 번들 ID에 `com.onongo1974.teslacluster` 를 등록해야 인증이 통과합니다.
2. 앱 → 오른쪽 위 ⚙️ **설정** → **카카오내비 (지도·길안내)** 섹션 → 네이티브 앱 키 붙여넣기 → **키 저장 및 SDK 초기화**
3. 상태가 `준비됨 · KNSDK 1.12.22` 로 바뀌면 끝. 키는 이 기기의 **Keychain**(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)에만 저장됩니다.
4. 데모 모드를 끄고 ⚙️ 설정 → **목적지 검색 · 길안내 시작**으로 목적지를 검색하면 카카오내비 전체 화면 지도로 길안내가 시작됩니다.

> 키 없이 화면 배치를 먼저 보고 싶다면 설정의 **데모 모드**를 켜세요. 가상 지도 위에서 HUD를 바로 미리 볼 수 있습니다.

## 빌드 (GitHub Actions 무료 macOS 러너)

`.github/workflows/build-ipa.yml` 이 `push`(main) 또는 `workflow_dispatch` 시 자동으로 실행됩니다. (`runs-on: macos-15-intel`)

1. `xcodegen generate` 로 `.xcodeproj` 생성 (`project.yml`, Swift Package: TeslaBLEKeyKit + KNSDK-UI 1.12.22)
2. `xcodebuild build` 를 무서명(`CODE_SIGNING_ALLOWED=NO`)으로 실행해 `.app` 생성
3. `Payload/` 에 넣어 `TeslaCluster.ipa` 로 압축
4. Actions 아티팩트 업로드 + GitHub Release(`build-<run number>`) 첨부

### 프로젝트 설정 요점 (project.yml)

- `SWIFT_OBJC_BRIDGING_HEADER: TeslaCluster/TeslaCluster-Bridging-Header.h` — Swift에서 Objective-C 기반 KNSDK를 쓰기 위한 공식 방식
- `DEFINES_MODULE: YES`
- `KNSDK-UI` 패키지는 `exactVersion: 1.12.22`, 제품 `KNSDK`
- Info.plist: `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, 카카오 SDK 안내대로 `NSAppTransportSecurity`(kakao.com / kakaocorp.com 예외), `UIBackgroundModes`에 `bluetooth-central` + `location` + `audio`

## iPhone 설치 (SideStore)

1. iPhone에 [SideStore](https://sidestore.io/)를 설치하고 무료 Apple ID(서브 계정 권장)로 로그인합니다. (최초 1회 PC 페어링 필요)
2. 사파리에서 최신 빌드의 `.ipa`를 엽니다.
   - Releases 페이지: `https://github.com/onongo1974/dh/releases/latest`
   - 직접 링크: `https://github.com/onongo1974/dh/releases/latest/download/TeslaCluster.ipa`
3. 공유 시트 → SideStore에서 설치합니다. (무서명 `.ipa`이므로 SideStore가 서명합니다)

## 차량 페어링 순서 (Tesla BLE)

1. 앱 → 오른쪽 위 ⚙️ **설정 및 페어링**
2. **차량 VIN(17자리)** 입력
3. **BLE 키 생성** (없을 때만; 자동으로 Keychain에 저장)
4. **차량에 키 등록 (addKey)** 누르기 → 차량 근처에서 차량이 깨어 있는 상태로 진행
5. **차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인**
6. **차량에 연결** 누르기 → 오른쪽 위 BLE 알약의 점이 초록색이 되면 완료
7. 계기판 화면 왼쪽 클러스터에서 BLE 속도·기어·배터리를, 설정의 차량 원터치 제어에서 잠금·트렁크·프렁크·공조를 사용

## Privacy

- VIN은 앱의 UserDefaults에만 저장됩니다.
- BLE 키와 카카오 네이티브 앱 키는 iOS Keychain(이 기기 전용)에만 저장됩니다.
- 카카오내비 SDK는 지도·경로·안전운행(단속카메라) 정보를 위해 카카오모빌리티 서버와 위치 정보를 사용합니다. 앱 자체의 광고·분석 도구는 없습니다.

## Disclaimer

이 앱은 Tesla 공식 앱이 아니며, Tesla, Inc. 및 그 계열사와 아무런 제휴가 없습니다. 차량 제어는 반드시 운전자가 안전한 상황에서 직접 확인하며 사용하세요. 지도·길안내 정보는 참고용이며 실제 도로 상황과 표지판을 우선하세요.
