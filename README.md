# TeslaCluster 🚘🧭

Tesla(2026 Model Y Juniper 포함, 차량 SW 2024.38 이상)와 **iPhone이 블루투스(BLE)로 직접 통신**해 실시간 계기판 정보를 읽고 간단한 차량 제어를 할 수 있으며, **카카오내비 iOS 길찾기 UI SDK(KNSDK-UI)** 로 화면 전체를 채우는 내비 지도 위에 원하는 HUD 배치를 올리는 순수 SwiftUI iOS 앱입니다. Tesla Fleet API·유료 서버 없이 차량과 폰 사이에서만 동작하고, 지도·길안내만 카카오모빌리티 서버를 이용합니다.

> 개인 사용 목적의 비공식 앱이며 Tesla, Inc. 및 카카오모빌리티와 제휴·승인 관계가 없습니다.

## v2 화면 구성 (전체 화면 카카오내비 지도 + 커스텀 HUD)

- **지도**: 화면 전체를 카카오내비 지도(`KNNaviView`)로 채웁니다. (실제 길안내 중이 아니거나 데모 모드일 때는 가상 지도 프리뷰)
- **원형 속도 · 회생제동 게이지 (데모·대기: 왼쪽 위 / 실제 길안내: 상단 빈 영역)**
  - **현재 속도** — 어두운 반투명 원 안에 얇은 글씨(SF Rounded Light 52pt)로 표시, 아래에 작은 `km/h`. 차량 BLE 연결 시 BLE 속도, 미연결 시 카카오내비 GPS 속도, 데모 모드에서는 가상 주행 속도
  - **회생제동 강도** — 같은 원의 회색 게이지 위에, 출력이 음수(회생제동, `-powerKw / 65kW`)일 때 12시 방향부터 시계 방향으로 이어지는 초록색 호로 표시. 가속 중이거나 출력 정보가 없으면 회색 원만 유지
  - **단속카메라 제한속도 표지** — 한국식 흰 바탕·빨간 원 테두리·검정 숫자 원형 배지. 카카오내비 안전운행 정보(`KNGuide_Safety` → `KNSafety_Camera.speedLimit`)에서 읽고, 데모 모드에서는 9초마다 바뀌는 가상 단속 정보로 시뮬레이션하며, 제한속도 초과 시 붉게 강조. 실제 카카오내비 길안내 중에는 카카오내비 자체 단속 표지와 겹치지 않도록 숨김
- **진짜 작은 기어 · 배터리** — 게이지 바로 아래에 11pt 알약 하나(`D · 78%`, 연결 상태 점). 지도를 가리지 않도록 최소 크기
- **실제 길안내 겹침 방지** — `KNNaviView` 공개 하위 뷰(`curDirView`, `nextDirView`, `bottomView`)의 프레임을 읽어, 파란 TBT 패널·카카오내비 자체 속도/단속 표지·하단 상태바·자차 화살표·오른쪽 버튼 열을 피해 게이지를 배치. 실제 길안내 중에는 중복되는 하단 목적지 칩도 숨김
- **은은하게 떠 있는 컨트롤(오른쪽 위)**: 목적지 검색(🔍), 길안내 시작/종료(▶/■), 설정(⚙️)
- **차량 원터치 제어(오른쪽 아래)**: 자동차 아이콘을 누르면 잠금/해제 · 트렁크 · 프렁크 · 공조 버튼이 작은 서랍으로 펼쳐짐
- **하단 가운데**: 목적지 이름 · 남은 거리 · 남은 시간(실제 길안내) / 데모 목적지 표시
- **데모 모드** — 카카오 앱 키가 없어도 즉시 동작: 가상 지도 + 실시간으로 움직이는 속도·기어·배터리·단속카메라 제한속도 표지·제어 서랍을 그대로 미리 볼 수 있음

## 주요 기능

- **전체 화면 카카오내비 지도·길안내**
  - 목적지 장소 검색 → 현재 위치(GPS)에서 경로 생성 → `KNNaviView` 전체 화면 안내(카카오내비 UI: 회전 안내, 남은 거리/시간, 음성 안내)
  - 길안내 중 GPS 속도·단속카메라(과속/구간단속/이동식) 제한속도·남은 거리/시간을 HUD로 전달
  - 전기차(테슬라 모델 Y) 기준 경로 설정(`KNCarType_1`, `KNCarFuel_Electric`)
- **Tesla BLE 계기판 (v1 기능 유지)**
  - 차량 VIN(17자리), P-256 BLE 키 생성·Keychain 보관, 차량에 키 등록(`addKey`)
  - 속도·기어·출력/회생제동·배터리·주행가능거리·타이어 공기압·문/트렁크/프렁크/충전구 상태
  - 원터치 제어: 잠금/해제, 트렁크, 프렁크, 공조
  - **데모 모드**: 차량 없이 가상 주행으로 화면 테스트
- **사용 라이브러리**
  - [`misakatao/TeslaBLEKeyKit`](https://github.com/misakatao/TeslaBLEKeyKit) (Swift 5.9, iOS 16+)
  - [`kakaomob/KNSDK-UI`](https://github.com/kakaomob/KNSDK-UI) `v1.12.22` — SPM 제품 이름 `KNSDK` (iOS 15+, Objective-C SDK → 브리징 헤더로 연동)

## 카카오내비 앱 키 설정 (중요 · 공개 저장소 보안)

`onongo1974/dh` 저장소는 **공개 저장소**이므로 카카오 네이티브 앱 키를 코드·저장소에 **절대 넣지 않습니다**. 키는 사용자가 iPhone 안에서 직접 입력합니다.

1. [카카오디벨로퍼스](https://developers.kakao.com) → 내 애플리케이션 → 앱 선택 → **플랫폼 키** → **네이티브 앱 키** 복사
   - 같은 화면의 (iOS) 번들 ID에 `com.onongo1974.teslacluster` 를 등록해야 인증이 통과합니다.
2. 앱 → 오른쪽 위 ⚙️ **설정** → **카카오내비 (지도·길안내)** 섹션 → 네이티브 앱 키 붙여넣기 → **키 저장 및 SDK 초기화**
3. 상태가 `준비됨 · KNSDK 1.12.22` 로 바뀌면 끝. 키는 이 기기의 **Keychain**(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)에만 저장됩니다.
4. 데모 모드를 끄고 오른쪽 위 🔍 로 목적지를 검색하면 카카오내비 전체 화면 지도로 길안내가 시작됩니다.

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
6. **차량에 연결** 누르기 → HUD 왼쪽 위 상태 점이 초록색이 되면 완료
7. 지도 화면 왼쪽 위에서 BLE 속도·기어·배터리를, 오른쪽 아래 자동차 버튼에서 원터치 제어를 사용

## Privacy

- VIN은 앱의 UserDefaults에만 저장됩니다.
- BLE 키와 카카오 네이티브 앱 키는 iOS Keychain(이 기기 전용)에만 저장됩니다.
- 카카오내비 SDK는 지도·경로·안전운행(단속카메라) 정보를 위해 카카오모빌리티 서버와 위치 정보를 사용합니다. 앱 자체의 광고·분석 도구는 없습니다.

## Disclaimer

이 앱은 Tesla 공식 앱이 아니며, Tesla, Inc. 및 그 계열사와 아무런 제휴가 없습니다. 차량 제어는 반드시 운전자가 안전한 상황에서 직접 확인하며 사용하세요. 지도·길안내 정보는 참고용이며 실제 도로 상황과 표지판을 우선하세요.
