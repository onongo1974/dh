# TeslaCluster 🚘

Tesla(2026 Model Y Juniper 포함, 차량 SW 2024.38 이상)와 **iPhone이 블루투스(BLE)로 직접 통신**해 실시간 계기판 정보를 보여 주고 간단한 차량 제어를 할 수 있는 순수 SwiftUI iOS 앱입니다. Tesla Fleet API·유료 서버 없이, 차량과 폰 사이에서만 동작합니다.

> 개인 사용 목적의 비공식 앱이며 Tesla, Inc.와 제휴·승인 관계가 없습니다.

## 주요 기능

- **메인 계기판** (가로·세로 대응 다크 UI)
  - 속도계(`km/h`), 기어 인디케이터(`P · R · N · D`), 실시간 출력/회생제동 게이지(kW)
  - 배터리 잔량(%)과 주행가능거리(km)
  - 타이어 4바퀴 공기압(PSI)
  - 문 4곳 · 트렁크 · 프렁크 · 충전구 열림 상태
  - 상단 연결 상태 배지(연결됨 / 스캔 중 / 연결 끊김 / 데모 모드)
  - 하단 원터치 제어: 잠금/해제, 트렁크 열기/닫기, 프렁크 열기, 공조 켜기/끄기
- **페어링 및 설정**
  - VIN(17자리) 입력 — 기기(UserDefaults)에만 저장
  - P-256 BLE 키 생성/보관 — iOS Keychain(이 기기 전용)
  - 차량 화이트리스트 등록(`addKey`) — 차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인
  - **데모 모드** — 차량 없이도 가상 주행(속도·기어·출력·배터리·공기압)으로 화면 테스트
- **BLE 라이브러리**: [`misakatao/TeslaBLEKeyKit`](https://github.com/misakatao/TeslaBLEKeyKit) (Swift 5.9, iOS 16+, 순수 Swift)

## 빌드 (GitHub Actions 무료 macOS 러너)

`.github/workflows/build-ipa.yml` 이 `push`(main) 또는 `workflow_dispatch` 시 자동으로 실행됩니다.

1. `xcodegen generate` 로 `.xcodeproj` 생성 (`project.yml`)
2. `xcodebuild build` 를 무서명(`CODE_SIGNING_ALLOWED=NO`)으로 실행해 `.app` 생성
3. `Payload/` 에 넣어 `TeslaCluster.ipa` 로 압축
4. Actions 아티팩트 업로드 + GitHub Release(`build-<run number>`) 첨부

## iPhone 설치 (SideStore)

1. iPhone에 [SideStore](https://sidestore.io/)를 설치하고 무료 Apple ID(서브 계정 권장)로 로그인합니다. (최초 1회 PC 페어링 필요)
2. 사파리에서 최신 빌드의 `.ipa`를 엽니다.
   - Releases 페이지: `https://github.com/onongo1974/dh/releases/latest`
   - 직접 링크: `https://github.com/onongo1974/dh/releases/latest/download/TeslaCluster.ipa`
3. 공유 시트 → SideStore에서 설치합니다. (무서명 `.ipa`이므로 SideStore가 서명합니다)

## 차량 페어링 순서

1. 앱 → 오른쪽 위 ⚙️ **설정 및 페어링**
2. **차량 VIN(17자리)** 입력
3. **BLE 키 생성** (없을 때만; 자동으로 Keychain에 저장)
4. **차량에 키 등록 (addKey)** 누르기 → 차량 근처에서 차량이 깨어 있는 상태로 진행
5. **차량 센터 콘솔에 실물 카드키를 대고 차량 화면에서 승인**
6. **차량에 연결** 누르기 → 상단 배지가 "연결됨"으로 바뀌면 완료
7. 계기판 화면에서 속도·기어·배터리·공기압·문 상태 및 하단 제어 버튼 사용

> 키를 등록하지 않고 화면만 먼저 보고 싶다면 설정에서 **데모 모드**를 켜면 됩니다.

## Privacy

- VIN은 앱의 UserDefaults에만 저장됩니다.
- BLE 키는 iOS Keychain(이 기기 전용)에만 저장됩니다.
- 네트워크 통신, 텔레메트리, 광고, 분석 도구가 없습니다.

## Disclaimer

이 앱은 Tesla 공식 앱이 아니며, Tesla, Inc. 및 그 계열사와 아무런 제휴가 없습니다. 차량 제어는 반드시 운전자가 안전한 상황에서 직접 확인하며 사용하세요.
