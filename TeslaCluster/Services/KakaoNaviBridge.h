//
//  KakaoNaviBridge.h
//  TeslaCluster
//
//  카카오내비 iOS UI SDK(KNSDK-UI v1.12.22)의 Objective-C API를 Swift에서 쓰기 쉽게 감싼 브리지.
//  - SDK 초기화(네이티브 앱 키는 앱에 하드코딩하지 않고 사용자가 설정 화면에서 입력)
//  - 장소 검색(reqPoiText:page:completion:)
//  - 경로 생성(makeTripWithStart:goal:vias:completion:) 및 KNNaviView 전체 화면 안내
//  - KNGuidance 델리게이트를 받아 속도·단속카메라 제한속도·남은 거리/시간을 Swift로 전달
//
//  이 헤더에는 KNSDK 타입을 노출하지 않습니다. (Swift 쪽은 KakaoNaviBridgeDelegate 만 보면 됩니다.)
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 브리지(카카오내비 SDK) 상태.
typedef NS_ENUM(NSInteger, KakaoNaviBridgeState) {
    KakaoNaviBridgeStateIdle = 0,      // 초기화되지 않음
    KakaoNaviBridgeStateInitializing,  // 인증(초기화) 진행 중
    KakaoNaviBridgeStateReady,         // 인증 완료, 길안내 대기
    KakaoNaviBridgeStateRouting,       // 경로를 만들고 있음
    KakaoNaviBridgeStateGuiding,       // 길안내 중 (KNNaviView 생성됨)
    KakaoNaviBridgeStateFailed         // 초기화 실패
};

/// 장소 검색 결과 한 건 (KATEC 좌표 + WGS84 좌표).
@interface KakaoNaviPlace : NSObject

@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *address;
@property (nonatomic, copy, readonly) NSString *poiId;
/// KATEC 좌표 (KNPOI 생성에 그대로 사용)
@property (nonatomic, assign, readonly) NSInteger katecX;
@property (nonatomic, assign, readonly) NSInteger katecY;
/// WGS84 좌표 (표시용)
@property (nonatomic, assign, readonly) double latitude;
@property (nonatomic, assign, readonly) double longitude;

/// WGS84 좌표로 KakaoNaviPlace를 만듭니다.
/// (Apple MapKit MKLocalSearch 대체 검색 결과 → 카카오내비 경로 요청용)
+ (instancetype)placeWithName:(NSString *)name
                     address:(NSString *)address
                   longitude:(double)longitude
                    latitude:(double)latitude
    NS_SWIFT_NAME(place(name:address:longitude:latitude:));

@end

/// Swift(KakaoNaviManager)가 받는 콜백. 모두 메인 스레드에서 호출됩니다.
@protocol KakaoNaviBridgeDelegate <NSObject>
@optional

/// 브리지 상태 변경.
- (void)bridgeDidChangeState:(KakaoNaviBridgeState)state
                     message:(nullable NSString *)message
    NS_SWIFT_NAME(bridge(didChangeState:message:));

/// 길안내 GPS 속도(km/h) 갱신.
- (void)bridgeDidUpdateLocationSpeed:(NSInteger)speedKph
    NS_SWIFT_NAME(bridge(didUpdateLocationSpeed:));

/// 활성 단속카메라(과속·구간단속) 정보.
/// 키: active(Bool), limit(Int km/h), overspeed(Bool), distanceM(Int, -1=모름),
///     kind(String), variable(Bool), sectionAverage(Int), remainTime(Int, 초)
- (void)bridgeDidUpdateCameraInfo:(NSDictionary<NSString *, id> *)info
    NS_SWIFT_NAME(bridge(didUpdateCameraInfo:));

/// 남은 거리·시간·주행 거리.
/// 키: distanceM(Int), timeS(Int), elapsedDistM(Int, 지금까지 주행한 경로 거리)
- (void)bridgeDidUpdateRouteInfo:(NSDictionary<NSString *, id> *)info
    NS_SWIFT_NAME(bridge(didUpdateRouteInfo:));

/// 회전 안내(TBT)·차선 안내 정보 갱신 (KNGuide_Route.curDirection / nextDirection / lane).
/// 키: rgCode(Int, -1=없음), distanceM(Int, -1=모름), nodeName(String), directionName(String),
///     roadName(String), laneRgCode(Int), laneDistanceM(Int, -1=모름),
///     nextRgCode(Int), nextNodeName(String), nextDirectionName(String), nextDistanceM(Int, -1=모름),
///     lanes(Array of Dictionary: turnType, pocketType, busType, facilityType, highlightType, suggest, colorType)
- (void)bridgeDidUpdateTurnGuide:(NSDictionary<NSString *, id> *)info
    NS_SWIFT_NAME(bridge(didUpdateTurnGuide:));

/// KNNaviView(전체 화면 지도)가 만들어졌을 때. 호스트 뷰에 붙여 달라는 신호.
- (void)bridgeDidAttachNaviView:(UIView *)naviView
    NS_SWIFT_NAME(bridge(didAttachNaviView:));

/// KNNaviView가 제거되었을 때.
- (void)bridgeDidDetachNaviView NS_SWIFT_NAME(bridgeDidDetachNaviView());

/// KNNaviView 지도 안의 카카오 "현위치로" 버튼을 찾아 숨겼는지 알려 줍니다.
/// (숨기면 true → 웹 HUD 배터리·주행거리 줄을 원래 정렬 위치로 되돌립니다.)
- (void)bridgeDidChangeNativeLocButtonHidden:(BOOL)hidden
    NS_SWIFT_NAME(bridge(didChangeNativeLocButtonHidden:));

/// 길안내가 끝났을 때(도착 후 닫기 등).
- (void)bridgeDidEndGuidance NS_SWIFT_NAME(bridgeDidEndGuidance());

/// SDK가 위치 권한을 필요로 할 때.
- (void)bridgeNeedsLocationAuthorization NS_SWIFT_NAME(bridgeNeedsLocationAuthorization());

/// 로그 한 줄.
- (void)bridgeDidLog:(NSString *)message
    NS_SWIFT_NAME(bridge(didLog:));

@end

@interface KakaoNaviBridge : NSObject

+ (instancetype)sharedBridge NS_SWIFT_NAME(shared());

@property (nonatomic, weak, nullable) id<KakaoNaviBridgeDelegate> delegate;
@property (nonatomic, assign, readonly) KakaoNaviBridgeState state;
@property (nonatomic, assign, readonly) BOOL isInitialized;
/// 현재 KNNaviView (UIView로 노출). 없으면 nil.
@property (nonatomic, strong, nullable, readonly) UIView *naviView;

/// 초기화된 뒤에만 값이 있습니다. (예: "1.12.22")
- (NSString *)sdkVersionString NS_SWIFT_NAME(sdkVersion());

/// KNSDK를 네이티브 앱 키로 초기화합니다. 결과는 메인 스레드 콜백으로 전달됩니다.
- (void)initializeWithAppKey:(NSString *)appKey
               clientVersion:(NSString *)clientVersion
                  completion:(void (^ _Nullable)(BOOL success, NSString * _Nullable errorMessage))completion
    NS_SWIFT_NAME(initialize(appKey:clientVersion:completion:));

/// SDK 인스턴스를 정리합니다. (키를 바꾸거나 삭제할 때)
- (void)shutdown;

/// 장소 검색 (KNSDK.reqPoiText:page:completion:)
- (void)searchPlaces:(NSString *)query
                page:(NSInteger)page
          completion:(void (^)(NSArray<KakaoNaviPlace *> * _Nullable places, NSString * _Nullable errorMessage))completion
    NS_SWIFT_NAME(search(query:page:completion:));

/// 현재 위치에서 place까지 길안내를 시작합니다.
/// 경로 생성 → KNNaviView 생성 → 길안내 시작.
- (void)startGuidanceToPlace:(KakaoNaviPlace *)place
                  completion:(void (^ _Nullable)(BOOL success, NSString * _Nullable errorMessage))completion
    NS_SWIFT_NAME(startGuidance(to:completion:));

/// 경유지·경로 옵션을 포함한 길안내 시작.
/// priority: 0 추천, 1 시간 우선, 2 거리 우선, 3 고속도로 우선, 4 큰길 우선, 5 선호
/// avoidFare: YES 면 유료도로 회피(KNRouteAvoidOption_Fare)
- (void)startGuidanceToPlace:(KakaoNaviPlace *)place
                   viaPlaces:(NSArray<KakaoNaviPlace *> * _Nullable)viaPlaces
                    priority:(NSInteger)priority
                   avoidFare:(BOOL)avoidFare
                  completion:(void (^ _Nullable)(BOOL success, NSString * _Nullable errorMessage))completion
    NS_SWIFT_NAME(startGuidance(to:via:priority:avoidFare:completion:));

/// 현재 위치에서 place까지의 경로 옵션 5종(내비추천·빠른/최단·큰길 우선·무료도로·고속도로 우선)을
/// 실제 카카오 KNSDK(KNTrip routeWithPriority:avoidOptions:)로 계산해 돌려줍니다.
/// 결과 배열 항목 키: key(String: rec|fast|wide|free|hw), distanceM(Int, m), timeS(Int, s), tollWon(Int, 원),
///                  polyline(Array of [lat, lng] — KNRoute.routePolylineWGS84 실제 경로 좌표, 최대 140점 샘플)
/// 계산에 성공한 옵션만 들어오며, 하나도 얻지 못하면 options=nil 과 errorMessage 를 돌려줍니다.
- (void)requestRouteOptionsToPlace:(KakaoNaviPlace *)place
                        viaPlaces:(NSArray<KakaoNaviPlace *> * _Nullable)viaPlaces
                       completion:(void (^)(NSArray<NSDictionary<NSString *, id> *> * _Nullable options, NSString * _Nullable errorMessage))completion
    NS_SWIFT_NAME(requestRouteOptions(to:via:completion:));

/// 길안내를 종료하고 KNNaviView를 제거합니다.
- (void)stopGuidance NS_SWIFT_NAME(stopGuidance());

/// KNNaviView 내장 HUD(1·2차 TBT 패널, 하단 바, 메뉴, 속도·단속 표지 등)를 숨겨
/// 지도(경로선·자차·지도 이동/확대)만 남깁니다. KNNaviView.mapView 는 그대로 표시합니다.
- (void)hideBuiltInOverlays NS_SWIFT_NAME(hideBuiltInOverlays());

/// 숨어 있는 카카오 지도의 "현위치로" 버튼을 대신 눌러 지도를 현위치·안내 시점으로 되돌립니다.
/// (HUD 의 다크 "현위치로" 버튼 → JS recenterMap → 이 메서드)
- (void)recenterMap NS_SWIFT_NAME(recenterMap());

/// KNSDK GPS가 아직 위치를 못 잡았을 때 쓸 출발지(WGS84). CoreLocation 위치로 갱신.
- (void)updateFallbackStartLatitude:(double)latitude
                          longitude:(double)longitude
    NS_SWIFT_NAME(updateFallbackStart(latitude:longitude:));

@end

NS_ASSUME_NONNULL_END
