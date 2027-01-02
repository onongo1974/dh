//
//  KakaoNaviBridge.m
//  TeslaCluster
//
//  아래 선택자·타입은 KNSDK-UI v1.12.22 의 실제 헤더에서 확인한 것입니다.
//    - <KNSDK/KNSDK.h>          : KNSDK (+sharedInstance, initializeWithAppKey:..., makeTripWithStart:..., reqPoiText:page:completion:, convert..., sharedGpsManager, sharedGuidance)
//    - <KNSDK/KNGuidance.h>     : KNGuidance 델리게이트 프로토콜 6종, startWithTrip:priority:avoidOptions:, stop
//    - <KNSDK/KNDriveGuidance.h>: KNDriveGuidance(startWithTrip:priority:avoidOptions:, stop, cancelRoute)
//    - <KNSDK/KNNaviView.h>     : KNNaviView(initWithGuidance:trip:routeOption:avoidOption:, sndVolume:, useDarkMode:, pauseView, releaseView, delegate 프로토콜 3종)
//    - <KNSDK/KNSafety.h>       : KNSafety, KNSafety_Camera(speedLimit, isVariableSpeedLimit, onViolation), KNSafety_Section
//    - <KNSDK/KNGuide_Safety.h> : KNGuide_Safety.safetiesOnGuide
//    - <KNSDK/KNTrip.h>         : KNTrip(GuidanceExtension: remainDist, remainTime, remainCost)
//    - <KNSDK/KNRoute.h>        : KNRoute(routePolylineWGS84 — WGS84 경로 좌표 배열)
//      · build-20: KNSDK 1.12.22 바이너리에서 -[KNRoute routePolylineWGS84] 구현을 확인했습니다.
//        반환 배열의 각 원소는 NSDictionary @{@"x": 경도(double), @"y": 위도(double), @"trfSt": 교통상태(int)}.
//        세로 경로 선택 화면의 실제 지도(MKMapView)에 이 실제 좌표만 그립니다. (가짜 곡선 금지)
//      · build-20: 가로 주행 화면 우하단의 흰색 카카오 경로 요약/비교 카드는 KNSDK 내장 뷰
//        (KNDestInfoView·KNDestInfoCellView·KNMultiRouteView·KNRouteChangeView 및 "분·km·원" 텍스트를 함께
//        가진 소형 카드)라서 hideBuiltInOverlays 가 지도·3D 버튼·경로선은 건드리지 않고 그것만 숨깁니다.
//

#import "KakaoNaviBridge.h"

#import <AVFoundation/AVFoundation.h>
#import <KNSDK/KNSDK.h>
#import <KNSDK/KNNaviView.h>
#import <math.h>

/// KNSDK-UI 1.12.22 공개 헤더(KNNaviView.h / KNNaviMapView.h)에는 노출되지 않았지만
/// KNSDK 바이너리의 Objective-C 메서드 목록에서 확인한 현위치 복귀 API.
///   - KNNaviMapView: -goToCurPos (v16@0:8), -mapStateNone (v16@0:8)
///   - KNNaviView:    -goToCurPos: (v24@0:8@16), -goToCurPos (v16@0:8)
/// respondsToSelector 로 확인한 뒤에만 호출합니다.
@interface KNNaviMapView (MyNvPrivateRecenter)
- (void)goToCurPos;
- (void)mapStateNone;
@end

@interface KNNaviView (MyNvPrivateRecenter)
- (void)goToCurPos;
@end

static NSString * const kKakaoNaviUserKeyDefaultsKey = @"kakaoNaviUserKey";

#pragma mark - KakaoNaviPlace

@interface KakaoNaviPlace ()
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *address;
@property (nonatomic, copy, readwrite) NSString *poiId;
@property (nonatomic, assign, readwrite) NSInteger katecX;
@property (nonatomic, assign, readwrite) NSInteger katecY;
@property (nonatomic, assign, readwrite) double latitude;
@property (nonatomic, assign, readwrite) double longitude;
@end

@implementation KakaoNaviPlace

- (instancetype)initWithName:(NSString *)name
                     address:(NSString *)address
                       poiId:(NSString *)poiId
                     katecX:(NSInteger)katecX
                     katecY:(NSInteger)katecY
                  latitude:(double)latitude
                 longitude:(double)longitude {
    self = [super init];
    if (self) {
        _name = [name copy];
        _address = [address copy];
        _poiId = [poiId copy];
        _katecX = katecX;
        _katecY = katecY;
        _latitude = latitude;
        _longitude = longitude;
    }
    return self;
}

+ (instancetype)placeWithName:(NSString *)name
                     address:(NSString *)address
                   longitude:(double)longitude
                    latitude:(double)latitude {
    NSInteger kx = 0;
    NSInteger ky = 0;
    // 한국 영역(WGS84)이고 KNSDK가 준비되어 있으면 KATEC 좌표로 변환해 둡니다.
    // (SDK가 아직 없더라도 WGS84는 저장해 두고, 경로 요청 직전에 다시 변환합니다.)
    if (longitude >= 124.0 && longitude <= 133.0 && latitude >= 33.0 && latitude <= 39.0) {
        if (KakaoNaviBridge.sharedBridge.isInitialized) {
            KNSDK *sdk = [KNSDK sharedInstance];
            if (sdk != nil) {
                IntPoint point = [sdk convertWGS84ToKATECWithLongitude:longitude latitude:latitude];
                kx = point.x;
                ky = point.y;
            }
        }
    }
    NSString *resolvedName = name.length > 0 ? name : (address.length > 0 ? address : @"이름 없는 장소");
    return [[KakaoNaviPlace alloc] initWithName:resolvedName
                                        address:(address ?: @"")
                                          poiId:@""
                                         katecX:kx
                                         katecY:ky
                                       latitude:latitude
                                      longitude:longitude];
}

@end

#pragma mark - KakaoNaviBridge

@interface KakaoNaviBridge () <
    KNSDKDelegate,
    KNGuidance_GuideStateDelegate,
    KNGuidance_LocationGuideDelegate,
    KNGuidance_RouteGuideDelegate,
    KNGuidance_SafetyGuideDelegate,
    KNGuidance_VoiceGuideDelegate,
    KNGuidance_CitsGuideDelegate,
    KNNaviView_GuideStateDelegate,
    KNNaviView_StateDelegate>

@property (nonatomic, assign, readwrite) KakaoNaviBridgeState state;
@property (nonatomic, assign, readwrite) BOOL isInitialized;
@property (nonatomic, strong, nullable, readwrite) UIView *naviView;

@property (nonatomic, strong, nullable) KNTrip *currentTrip;
@property (nonatomic, strong, nullable) KNLocation *lastLocation;
@property (nonatomic, strong, nullable) KNSafety_Camera *currentCamera;
@property (nonatomic, strong, nullable) KNGuide_Route *lastRouteGuide;
@property (nonatomic, strong, nullable) KNDirection *currentDirection;
@property (nonatomic, strong, nullable) KNDirection *nextDirection;
@property (nonatomic, strong, nullable) KNLane *currentLane;

@property (nonatomic, assign) BOOL lifecycleObserversInstalled;
@property (nonatomic, assign) BOOL nativeLocButtonHidden;
/// 라벨 문구로 찾아 숨긴 카카오 원본 "현위치로" 컨트롤(약한 참조). recenterMap 에서 재사용합니다.
@property (nonatomic, weak, nullable) UIView *nativeCurrentLocationButton;
/// build-20: 가로 주행 화면에서 숨긴 카카오 내장 경로 요약/비교 카드(흰색 카드) 약한 참조 + 로그용 클래스 이름.
@property (nonatomic, weak, nullable) UIView *nativeRouteSummaryCard;
@property (nonatomic, copy, nullable) NSString *nativeRouteSummaryCardName;

@property (nonatomic, assign) BOOL fallbackStartValid;
@property (nonatomic, assign) double fallbackLatitude;
@property (nonatomic, assign) double fallbackLongitude;
@end

@implementation KakaoNaviBridge

+ (instancetype)sharedBridge {
    static KakaoNaviBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[KakaoNaviBridge alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = KakaoNaviBridgeStateIdle;
        _isInitialized = NO;
    }
    return self;
}

- (NSString *)sdkVersionString {
    if (!self.isInitialized) { return @""; }
    NSString *version = [KNSDK sdkVersion];
    return version ?: @"";
}

#pragma mark - Lifecycle helpers

- (void)configureAudioSession {
    // 공식 안내: AVAudioSession을 설정하지 않으면 내비게이션 음성 안내가 중단될 수 있음.
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    [session setActive:NO error:&error];
    [session setMode:AVAudioSessionModeDefault error:nil];
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:&error];
    [session setActive:YES error:&error];
}

- (NSString *)userKey {
    // KNSDK 초기화의 appUserId(UserKey): 이 기기에서만 쓰는 임의 식별자.
    NSString *key = [[NSUserDefaults standardUserDefaults] stringForKey:kKakaoNaviUserKeyDefaultsKey];
    if (key.length == 0) {
        key = [[NSUUID UUID] UUIDString];
        [[NSUserDefaults standardUserDefaults] setObject:key forKey:kKakaoNaviUserKeyDefaultsKey];
    }
    return key;
}

- (void)installLifecycleObservers {
    if (self.lifecycleObserversInstalled) { return; }
    self.lifecycleObserversInstalled = YES;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(appWillResignActive) name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(appDidEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(appWillEnterForeground) name:UIApplicationWillEnterForegroundNotification object:nil];
    [center addObserver:self selector:@selector(appDidBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(appWillTerminate) name:UIApplicationWillTerminateNotification object:nil];
}

- (void)appWillResignActive {
    if (self.isInitialized) { [KNSDK handleWillResignActive]; }
}

- (void)appDidEnterBackground {
    if (self.isInitialized) { [KNSDK handleDidEnterBackground]; }
}

- (void)appWillEnterForeground {
    if (self.isInitialized) { [KNSDK handleWillEnterForeground]; }
}

- (void)appDidBecomeActive {
    if (self.isInitialized) { [KNSDK handleDidBecomeActive]; }
}

- (void)appWillTerminate {
    if (self.isInitialized) { [KNSDK handleWillTerminate]; }
}

#pragma mark - Init / shutdown

- (void)initializeWithAppKey:(NSString *)appKey
               clientVersion:(NSString *)clientVersion
                  completion:(void (^ _Nullable)(BOOL, NSString * _Nullable))completion {
    NSString *trimmed = [appKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (trimmed.length == 0) {
            if (completion) { completion(NO, @"카카오 네이티브 앱 키가 비어 있습니다."); }
            return;
        }
        [self configureAudioSession];
        [self setStateAndNotify:KakaoNaviBridgeStateInitializing message:nil];

        KNSDK *sdk = [KNSDK sharedInstance];
        if (sdk == nil) {
            NSString *msg = @"KNSDK 인스턴스를 만들지 못했습니다.";
            [self setStateAndNotify:KakaoNaviBridgeStateFailed message:msg];
            if (completion) { completion(NO, msg); }
            return;
        }
        sdk.delegate = self;

        NSString *appUserId = [self userKey];
        [sdk initializeWithAppKey:trimmed
                    clientVersion:clientVersion
                             csId:nil
                        appUserId:appUserId
                         langType:KNLanguageType_KOREAN
                          mapType:KNMapType_CloudMap
                       completion:^(KNError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error != nil) {
                    NSString *msg = [self messageForError:error];
                    self.isInitialized = NO;
                    [self setStateAndNotify:KakaoNaviBridgeStateFailed message:msg];
                    if (completion) { completion(NO, msg); }
                } else {
                    self.isInitialized = YES;
                    [self installLifecycleObservers];
                    [self setStateAndNotify:KakaoNaviBridgeStateReady message:nil];
                    if (completion) { completion(YES, nil); }
                }
            });
        }];
    });
}

- (void)shutdown {
    [self stopGuidance];
    if (self.isInitialized) {
        [KNSDK handleWillTerminate];
        [KNSDK releaseInstance];
    }
    self.isInitialized = NO;
    [self setStateAndNotify:KakaoNaviBridgeStateIdle message:nil];
}

#pragma mark - Search

- (void)searchPlaces:(NSString *)query
                page:(NSInteger)page
          completion:(void (^)(NSArray<KakaoNaviPlace *> * _Nullable, NSString * _Nullable))completion {
    NSString *q = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) {
        if (completion) { completion(@[], nil); }
        return;
    }
    if (!self.isInitialized) {
        if (completion) { completion(nil, @"카카오내비 SDK가 아직 준비되지 않았습니다. 설정에서 앱 키를 확인해 주세요."); }
        return;
    }
    KNSDK *sdk = [KNSDK sharedInstance];
    if (sdk == nil) {
        if (completion) { completion(nil, @"KNSDK를 사용할 수 없습니다."); }
        return;
    }
    [sdk reqPoiText:q
               page:(int)page
         completion:^(KNError * _Nullable error, NSDictionary * _Nullable result) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error != nil) {
                if (completion) { completion(nil, [self messageForError:error]); }
                return;
            }
            NSArray<KakaoNaviPlace *> *places = [self parsePlaces:result];
            if (completion) { completion(places, nil); }
        });
    }];
}

- (NSArray<KakaoNaviPlace *> *)parsePlaces:(nullable id)rawResult {
    id result = [self jsonObjectFromValue:rawResult];
    if (result == nil) {
        [self writeLog:@"reqPoiText 결과가 비어 있습니다 (nil)."];
        return @[];
    }
    if (![result isKindOfClass:[NSDictionary class]] && ![result isKindOfClass:[NSArray class]]) {
        [self writeLog:[NSString stringWithFormat:@"reqPoiText 결과 형식이 예상과 다릅니다 (%@)",
                        NSStringFromClass([result class])]];
        return @[];
    }

    // 1.12.22 KNSDK 바이너리에서 확인한 실제 응답 구조:
    //   · reqPoiText 는 api/v1/poi-search 를 호출하고 응답 JSON 을 NSDictionary 그대로 넘깁니다.
    //   · 응답은 {"address_result": {...}, "place_result": {...}} 이고,
    //     실제 장소 배열은 place_result["places"] 입니다.
    //     (KNSDK 바이너리의 테스트 블록들이 result[@"place_result"][@"places"] → 항목 x/y 를 읽음)
    //   · 최상위 "poi_list" 는 카테고리 검색(api/v1/poi-search-around) 응답의 키라서
    //     reqPoiText 응답에는 없습니다. (build-13 이 이 키만 찾다가 0건이 됨)
    NSArray *list = nil;
    if ([result isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)result;

        // 1순위: place_result 안의 places 배열.
        for (NSString *topKey in @[@"place_result", @"poi_result", @"search_result", @"places", @"poi_list", @"place_list"]) {
            id value = dict[topKey];
            if (value == nil) { continue; }
            NSArray *found = [self placeListFromContainer:value];
            if (found.count > 0) { list = found; break; }
        }
        // place_result 에 좌표가 있는 항목이 없으면 주소 검색 결과(address_result)도 확인합니다.
        if (list == nil) {
            for (NSString *topKey in @[@"address_result", @"address_list", @"addresses"]) {
                id value = dict[topKey];
                if (value == nil) { continue; }
                NSArray *found = [self placeListFromContainer:value];
                if (found.count > 0) { list = found; break; }
            }
        }
        // 마지막 방어: 응답 전체에서 장소 항목(x/y 등을 가진 딕셔너리) 배열을 찾습니다.
        if (list == nil) {
            list = [self findPlaceArrayIn:dict depth:0];
        }
    } else {
        list = [self findPlaceArrayIn:result depth:0];
    }

    NSMutableArray<KakaoNaviPlace *> *places = [NSMutableArray array];
    if ([list isKindOfClass:[NSArray class]]) {
        for (id item in list) {
            if (![item isKindOfClass:[NSDictionary class]]) { continue; }
            KakaoNaviPlace *place = [self placeFromDictionary:(NSDictionary *)item];
            if (place != nil) { [places addObject:place]; }
        }
    }

    if (places.count == 0) {
        // 디버그용: 값은 절대 기록하지 않고 키 이름·클래스·개수만 기록합니다. (앱 키·개인정보 보호)
        NSString *summary = [self describeResponseShape:result];
        NSString *firstItemKeys = @"(없음)";
        if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
            id first = list.firstObject;
            if ([first isKindOfClass:[NSDictionary class]]) {
                firstItemKeys = [[[(NSDictionary *)first allKeys] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "];
                if (firstItemKeys.length == 0) { firstItemKeys = @"(빈 딕셔너리)"; }
            } else {
                firstItemKeys = [NSString stringWithFormat:@"(%@)", NSStringFromClass([first class])];
            }
        }
        [self writeLog:[NSString stringWithFormat:@"reqPoiText 파싱 0건 · %@ · 후보 %lu건 · 첫 항목 키: [%@]",
                        summary,
                        (unsigned long)([list isKindOfClass:[NSArray class]] ? list.count : 0),
                        firstItemKeys]];
    }
    return places;
}

/// JSON 문자열·NSData 로 감싸진 응답도 Foundation 객체로 펼칩니다.
- (nullable id)jsonObjectFromValue:(nullable id)value {
    if (value == nil) { return nil; }
    NSData *data = nil;
    if ([value isKindOfClass:[NSString class]]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (text.length == 0 || ([text characterAtIndex:0] != '{' && [text characterAtIndex:0] != '[')) {
            return value;
        }
        data = [text dataUsingEncoding:NSUTF8StringEncoding];
    } else if ([value isKindOfClass:[NSData class]]) {
        data = (NSData *)value;
    } else {
        return value;
    }
    if (data.length == 0) { return nil; }
    NSError *error = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    return (error == nil) ? obj : nil;
}

/// 장소 항목 딕셔너리가 래퍼(place/poi/item/...) 안에 한 겹 더 들어 있는 변형을 펼칩니다.
- (NSDictionary *)unwrapPlaceItem:(NSDictionary *)dict {
    if (dict == nil) { return @{}; }
    NSArray<NSString *> *coordinateKeys = @[@"x", @"y", @"katec_x", @"katec_y", @"katecX", @"katecY",
                                            @"front_x", @"front_y", @"center_x", @"center_y",
                                            @"lon", @"lng", @"longitude", @"lat", @"latitude",
                                            @"x_wgs84", @"y_wgs84"];
    for (NSString *key in coordinateKeys) {
        if (dict[key] != nil) { return dict; }
    }
    for (NSString *wrapper in @[@"place", @"poi", @"item", @"place_info", @"poi_info", @"info", @"data"]) {
        id inner = dict[wrapper];
        if ([inner isKindOfClass:[NSDictionary class]]) { return (NSDictionary *)inner; }
    }
    return dict;
}

/// 후보 배열 중 라우팅에 쓸 좌표를 가진 항목이 하나라도 있는지 확인합니다.
- (BOOL)arrayLooksLikePlaceItems:(nullable NSArray *)array {
    if (![array isKindOfClass:[NSArray class]] || array.count == 0) { return NO; }
    NSInteger checked = 0;
    for (id item in array) {
        if (![item isKindOfClass:[NSDictionary class]]) { continue; }
        checked += 1;
        NSDictionary *target = [self unwrapPlaceItem:(NSDictionary *)item];
        NSNumber *x = [self firstNumberIn:target keys:@[@"x", @"katec_x", @"katecX", @"front_x", @"center_x", @"lon", @"lng", @"longitude", @"x_wgs84"]];
        NSNumber *y = [self firstNumberIn:target keys:@[@"y", @"katec_y", @"katecY", @"front_y", @"center_y", @"lat", @"latitude", @"y_wgs84"]];
        if (x != nil && y != nil) { return YES; }
        id guideList = target[@"guide_list"];
        if ([guideList isKindOfClass:[NSArray class]] && [guideList count] > 0 && [[guideList firstObject] isKindOfClass:[NSDictionary class]]) {
            NSDictionary *guide = [guideList firstObject];
            if (guide[@"x"] != nil && guide[@"y"] != nil) { return YES; }
        }
        if (checked >= 5) { break; }
    }
    return NO;
}

/// 값이 딕셔너리 항목 배열이면 그대로 돌려줍니다. JSON 문자열/NSData 도 펼칩니다.
- (nullable NSArray *)dictionaryArrayFromValue:(nullable id)value {
    id node = [self jsonObjectFromValue:value];
    if (![node isKindOfClass:[NSArray class]]) { return nil; }
    NSArray *arr = (NSArray *)node;
    for (id item in arr) {
        if ([item isKindOfClass:[NSDictionary class]]) { return arr; }
    }
    return nil;
}

/// place_result / address_result 같은 컨테이너에서 장소 항목 배열을 꺼냅니다.
- (nullable NSArray *)placeListFromContainer:(nullable id)container {
    id node = [self jsonObjectFromValue:container];
    if (node == nil) { return nil; }
    NSArray *direct = [self dictionaryArrayFromValue:node];
    if (direct.count > 0) { return direct; }
    if (![node isKindOfClass:[NSDictionary class]]) { return nil; }
    NSDictionary *dict = (NSDictionary *)node;

    // 실제 응답 키: place_result["places"]. 그 밖의 흔한 목록 키도 함께 확인합니다.
    NSArray<NSString *> *listKeys = @[@"places", @"place_list", @"poi_list", @"addresses", @"address_list",
                                      @"list", @"items", @"documents", @"pois", @"contents", @"result", @"data"];
    for (NSString *key in listKeys) {
        NSArray *arr = [self dictionaryArrayFromValue:dict[key]];
        if (arr.count > 0) { return arr; }
    }
    // 키 이름에 place/poi/addr/list/item/document 가 들어간 변형.
    for (id keyObj in dict.allKeys) {
        if (![keyObj isKindOfClass:[NSString class]]) { continue; }
        NSString *lower = [(NSString *)keyObj lowercaseString];
        if ([lower containsString:@"place"] || [lower containsString:@"poi"] || [lower containsString:@"addr"] ||
            [lower containsString:@"list"] || [lower containsString:@"item"] || [lower containsString:@"document"]) {
            NSArray *arr = [self dictionaryArrayFromValue:dict[keyObj]];
            if (arr.count > 0) { return arr; }
        }
    }
    return [self findPlaceArrayIn:dict depth:0];
}

/// 응답 딕셔너리에서 좌표를 가진 장소 항목 배열을 재귀적으로 찾습니다.
- (nullable NSArray *)findPlaceArrayIn:(id)node depth:(NSInteger)depth {
    if (node == nil || depth > 5) { return nil; }
    id expanded = [self jsonObjectFromValue:node];
    if (expanded == nil) { return nil; }
    if ([expanded isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)expanded;
        if ([self arrayLooksLikePlaceItems:arr]) { return arr; }
        for (id item in arr) {
            if ([item isKindOfClass:[NSDictionary class]] || [item isKindOfClass:[NSArray class]] ||
                [item isKindOfClass:[NSString class]] || [item isKindOfClass:[NSData class]]) {
                NSArray *found = [self findPlaceArrayIn:item depth:depth + 1];
                if (found != nil) { return found; }
            }
        }
        return nil;
    }
    if ([expanded isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)expanded;
        // 먼저 이 딕셔너리의 값들 중 장소 항목 배열인 것을 찾습니다.
        NSArray *keys = [dict.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (id key in keys) {
            NSArray *arr = [self dictionaryArrayFromValue:dict[key]];
            if (arr.count > 0 && [self arrayLooksLikePlaceItems:arr]) { return arr; }
        }
        for (id key in keys) {
            id value = dict[key];
            if ([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]] ||
                [value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSData class]]) {
                NSArray *found = [self findPlaceArrayIn:value depth:depth + 1];
                if (found != nil) { return found; }
            }
        }
    }
    return nil;
}

/// 파싱 실패 시 로그에 남길 최소 구조 설명(키·클래스·개수만, 값은 기록하지 않음).
- (NSString *)describeResponseShape:(id)result {
    id expanded = [self jsonObjectFromValue:result];
    if ([expanded isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)expanded;
        NSArray *keys = [dict.allKeys sortedArrayUsingSelector:@selector(compare:)];
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (id key in keys) {
            if (![key isKindOfClass:[NSString class]]) { continue; }
            id value = [self jsonObjectFromValue:dict[key]];
            NSString *desc = value != nil ? NSStringFromClass([value class]) : @"nil";
            if ([value isKindOfClass:[NSDictionary class]]) {
                NSMutableArray<NSString *> *subKeys = [NSMutableArray array];
                for (id sub in [(NSDictionary *)value allKeys]) {
                    if ([sub isKindOfClass:[NSString class]]) { [subKeys addObject:(NSString *)sub]; }
                }
                [subKeys sortUsingSelector:@selector(compare:)];
                desc = [NSString stringWithFormat:@"dict{%@}", [subKeys componentsJoinedByString:@","]];
            } else if ([value isKindOfClass:[NSArray class]]) {
                desc = [NSString stringWithFormat:@"array(%lu)", (unsigned long)[(NSArray *)value count]];
            }
            [parts addObject:[NSString stringWithFormat:@"%@=%@", (NSString *)key, desc]];
        }
        return [NSString stringWithFormat:@"최상위 키: [%@]", [parts componentsJoinedByString:@", "]];
    }
    if ([expanded isKindOfClass:[NSArray class]]) {
        return [NSString stringWithFormat:@"최상위 배열(%lu건)", (unsigned long)[(NSArray *)expanded count]];
    }
    return [NSString stringWithFormat:@"최상위 클래스: %@", expanded != nil ? NSStringFromClass([expanded class]) : @"nil"];
}

- (nullable KakaoNaviPlace *)placeFromDictionary:(NSDictionary *)dict {
    // place/poi/item 같은 래퍼 안에 실제 항목이 든 변형을 펼칩니다.
    dict = [self unwrapPlaceItem:dict];
    NSString *name = [self firstStringIn:dict keys:@[@"name", @"poi_name", @"place_name", @"title", @"placeName", @"poiName", @"branch_name", @"branchName"]];
    // SDK 파서는 rn_addr(도로명 주소)가 비어 있지 않으면 우선 사용하고, 없으면 addr 를 사용합니다.
    NSString *rnAddr = [self firstStringIn:dict keys:@[@"rn_addr", @"new_address", @"new_addr", @"road_address", @"road_address_name", @"road_name", @"roadName"]];
    NSString *baseAddr = [self firstStringIn:dict keys:@[@"addr", @"address", @"address_name", @"full_addr", @"full_address", @"desc"]];
    NSString *address = rnAddr.length > 0 ? rnAddr : baseAddr;
    NSString *poiId = [self firstStringIn:dict keys:@[@"poi_id", @"poiId", @"place_id", @"placeId", @"id"]];

    NSNumber *xNum = [self firstNumberIn:dict keys:@[@"x", @"katec_x", @"katecX", @"front_x", @"center_x", @"kx", @"cordx", @"cord_x"]];
    NSNumber *yNum = [self firstNumberIn:dict keys:@[@"y", @"katec_y", @"katecY", @"front_y", @"center_y", @"ky", @"cordy", @"cord_y"]];
    // 항목에 x/y 가 없고 guide_list[0].x/y 만 있는 변형도 처리합니다.
    if (xNum == nil || yNum == nil) {
        id guideList = dict[@"guide_list"];
        if ([guideList isKindOfClass:[NSArray class]] && [guideList count] > 0 && [[guideList firstObject] isKindOfClass:[NSDictionary class]]) {
            NSDictionary *guide = [guideList firstObject];
            if (xNum == nil) { xNum = [self firstNumberIn:guide keys:@[@"x", @"katec_x", @"katecX"]]; }
            if (yNum == nil) { yNum = [self firstNumberIn:guide keys:@[@"y", @"katec_y", @"katecY"]]; }
        }
    }
    NSNumber *lonNum = [self firstNumberIn:dict keys:@[@"lon", @"lng", @"longitude", @"front_lon", @"center_lon", @"x_wgs84", @"wgs84_x"]];
    NSNumber *latNum = [self firstNumberIn:dict keys:@[@"lat", @"latitude", @"front_lat", @"center_lat", @"y_wgs84", @"wgs84_y"]];

    KNSDK *sdk = [KNSDK sharedInstance];

    NSInteger kx = 0;
    NSInteger ky = 0;
    double lat = 0.0;
    double lon = 0.0;
    BOOL haveKatec = NO;

    if (xNum != nil && yNum != nil) {
        double xd = xNum.doubleValue;
        double yd = yNum.doubleValue;
        if (fabs(xd) > 1000.0 && fabs(yd) > 1000.0) {
            // KATEC 정수 좌표 (약 300k~650k)
            kx = (NSInteger)llround(xd);
            ky = (NSInteger)llround(yd);
            haveKatec = YES;
        } else if (xd >= 124.0 && xd <= 133.0 && yd >= 33.0 && yd <= 39.0) {
            lon = xd; lat = yd;             // x=경도, y=위도 (WGS84)
        } else if (xd >= 33.0 && xd <= 39.0 && yd >= 124.0 && yd <= 133.0) {
            lat = xd; lon = yd;             // x=위도, y=경도
        }
    }
    if (!haveKatec && (lat == 0.0 || lon == 0.0) && lonNum != nil && latNum != nil) {
        lon = lonNum.doubleValue;
        lat = latNum.doubleValue;
    }
    if (!haveKatec && lon != 0.0 && lat != 0.0 && sdk != nil) {
        IntPoint point = [sdk convertWGS84ToKATECWithLongitude:lon latitude:lat];
        kx = point.x;
        ky = point.y;
        haveKatec = (kx != 0 || ky != 0);
    }
    if (!haveKatec) { return nil; }

    if ((lat == 0.0 || lon == 0.0) && sdk != nil) {
        DoublePoint wgs = [sdk convertKATECToWGS84WithX:(SInt32)kx y:(SInt32)ky];
        lon = wgs.x;
        lat = wgs.y;
    }

    if (name.length == 0) {
        name = (address.length > 0) ? address : @"이름 없는 장소";
    }
    return [[KakaoNaviPlace alloc] initWithName:name
                                        address:(address ?: @"")
                                          poiId:(poiId ?: @"")
                                         katecX:kx
                                         katecY:ky
                                       latitude:lat
                                      longitude:lon];
}

- (nullable NSString *)firstStringIn:(NSDictionary *)dict keys:(NSArray<NSString *> *)keys {
    for (NSString *key in keys) {
        id value = dict[key];
        if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
            return (NSString *)value;
        }
        if ([value isKindOfClass:[NSNumber class]]) {
            return [(NSNumber *)value stringValue];
        }
    }
    return nil;
}

- (nullable NSNumber *)firstNumberIn:(NSDictionary *)dict keys:(NSArray<NSString *> *)keys {
    for (NSString *key in keys) {
        id value = dict[key];
        if ([value isKindOfClass:[NSNumber class]]) {
            return (NSNumber *)value;
        }
        if ([value isKindOfClass:[NSString class]]) {
            NSString *s = [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            s = [s stringByReplacingOccurrencesOfString:@"," withString:@""];
            if (s.length > 0) {
                NSScanner *scanner = [NSScanner scannerWithString:s];
                double parsed = 0.0;
                if ([scanner scanDouble:&parsed]) {
                    return @(parsed);
                }
            }
        }
    }
    return nil;
}

#pragma mark - Guidance start / stop

- (void)updateFallbackStartLatitude:(double)latitude longitude:(double)longitude {
    if (latitude != 0.0 && longitude != 0.0 &&
        latitude >= -90.0 && latitude <= 90.0 &&
        longitude >= -180.0 && longitude <= 180.0) {
        self.fallbackLatitude = latitude;
        self.fallbackLongitude = longitude;
        self.fallbackStartValid = YES;
    }
}

- (void)startGuidanceToPlace:(KakaoNaviPlace *)place
                  completion:(void (^ _Nullable)(BOOL, NSString * _Nullable))completion {
    [self startGuidanceToPlace:place viaPlaces:nil priority:0 avoidFare:NO completion:completion];
}

/// 출발지(KNSDK GPS 최근 위치 → CoreLocation 대체 위치)·목적지·경유지를 KNPOI 로 준비합니다.
/// - (BOOL) 반환값이 NO 이면 errorText 에 이유가 들어갑니다.
- (BOOL)prepareTripPoisForPlace:(KakaoNaviPlace *)place
                      viaPlaces:(NSArray<KakaoNaviPlace *> * _Nullable)viaPlaces
                       startPoi:(KNPOI * _Nullable * _Nullable)outStart
                        goalPoi:(KNPOI * _Nullable * _Nullable)outGoal
                       viaPois:(NSArray<KNPOI *> * _Nullable * _Nullable)outVias
                      errorText:(NSString * _Nullable * _Nullable)outError {
    KNSDK *sdk = [KNSDK sharedInstance];
    if (sdk == nil) {
        if (outError) { *outError = @"KNSDK를 사용할 수 없습니다."; }
        return NO;
    }
    if (place == nil) {
        if (outError) { *outError = @"목적지 정보가 없습니다."; }
        return NO;
    }

    // 출발지: KNSDK GPS 최근 위치(KATEC) → 없으면 CoreLocation WGS84 변환값.
    IntPoint startPoint = IntPointMake(0, 0);
    BOOL hasStart = NO;
    KNGPSData *gps = sdk.sharedGpsManager.recentGpsData;
    if (gps != nil && gps.valid && gps.pos.x > 0 && gps.pos.y > 0) {
        startPoint = IntPointMake((SInt32)llround(gps.pos.x), (SInt32)llround(gps.pos.y));
        hasStart = YES;
    } else if (self.fallbackStartValid) {
        startPoint = [sdk convertWGS84ToKATECWithLongitude:self.fallbackLongitude latitude:self.fallbackLatitude];
        hasStart = (startPoint.x != 0 || startPoint.y != 0);
    }
    if (!hasStart) {
        if (outError) { *outError = @"현재 위치를 확인하지 못했습니다. 위치 권한을 허용하고 잠시 뒤 다시 시도해 주세요."; }
        return NO;
    }

    NSInteger goalX = place.katecX;
    NSInteger goalY = place.katecY;
    if ((goalX == 0 || goalY == 0) && place.latitude != 0.0 && place.longitude != 0.0) {
        IntPoint converted = [sdk convertWGS84ToKATECWithLongitude:place.longitude latitude:place.latitude];
        if (converted.x != 0 || converted.y != 0) {
            goalX = converted.x;
            goalY = converted.y;
        }
    }
    if (goalX == 0 || goalY == 0) {
        if (outError) { *outError = @"목적지 좌표를 확인하지 못했습니다. 다른 검색 결과를 선택해 주세요."; }
        return NO;
    }

    KNPOI *startPoi = [[KNPOI alloc] initWithName:@"현재 위치" x:startPoint.x y:startPoint.y];
    NSString *goalAddress = place.address.length > 0 ? place.address : @"";
    KNPOI *goalPoi = [[KNPOI alloc] initWithName:place.name x:(SInt32)goalX y:(SInt32)goalY address:goalAddress];

    NSMutableArray<KNPOI *> *viaPois = [NSMutableArray array];
    for (KakaoNaviPlace *v in viaPlaces) {
        if (v == nil) { continue; }
        NSInteger vx = v.katecX;
        NSInteger vy = v.katecY;
        if ((vx == 0 || vy == 0) && v.latitude != 0.0 && v.longitude != 0.0) {
            IntPoint convertedVia = [sdk convertWGS84ToKATECWithLongitude:v.longitude latitude:v.latitude];
            vx = convertedVia.x;
            vy = convertedVia.y;
        }
        if (vx == 0 || vy == 0) { continue; }
        NSString *viaName = v.name.length > 0 ? v.name : @"경유지";
        KNPOI *viaPoi = [[KNPOI alloc] initWithName:viaName x:(SInt32)vx y:(SInt32)vy address:(v.address.length > 0 ? v.address : @"")];
        [viaPois addObject:viaPoi];
    }

    if (outStart) { *outStart = startPoi; }
    if (outGoal) { *outGoal = goalPoi; }
    if (outVias) { *outVias = viaPois; }
    return YES;
}

#pragma mark - Route options (실제 KNSDK 경로 계산)

/// KNSDK `-[KNRoute routePolylineWGS84]` 가 돌려주는 좌표 배열을 지도(MKMapView)용 [[lat, lng], ...] 로 정규화합니다.
/// - KNSDK 1.12.22 바이너리 확인: 각 원소는 NSDictionary @{@"x": 경도(double), @"y": 위도(double), @"trfSt": 교통상태(int)}.
/// - x/y 순서를 대한민국 좌표 범위(경도 124~133, 위도 33~39.5)로 검증해 잘못된 값은 버립니다.
/// - 원본 그대로는 수천 점이라 JSON 이 커지므로 최대 maxPoints 개로 균등 샘플링합니다. (첫 점·끝 점 유지)
static NSArray<NSArray<NSNumber *> *> *MyNvDownsampleRoutePolyline(NSArray *raw, NSUInteger maxPoints) {
    if (![raw isKindOfClass:[NSArray class]] || maxPoints < 2) { return @[]; }
    NSArray *items = (NSArray *)raw;
    if (items.count == 0) { return @[]; }
    NSMutableArray<NSArray<NSNumber *> *> *points = [NSMutableArray arrayWithCapacity:items.count];
    for (id item in items) {
        double a = 0.0;
        double b = 0.0;
        if ([item isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)item;
            id xValue = dict[@"x"];
            id yValue = dict[@"y"];
            if (![xValue isKindOfClass:[NSNumber class]] && ![xValue isKindOfClass:[NSString class]]) { continue; }
            if (![yValue isKindOfClass:[NSNumber class]] && ![yValue isKindOfClass:[NSString class]]) { continue; }
            a = [(NSNumber *)xValue doubleValue];
            b = [(NSNumber *)yValue doubleValue];
        } else if ([item isKindOfClass:[NSArray class]]) {
            NSArray *pair = (NSArray *)item;
            if (pair.count < 2) { continue; }
            a = [(NSNumber *)pair[0] doubleValue];
            b = [(NSNumber *)pair[1] doubleValue];
        } else {
            continue;
        }
        BOOL aIsLng = (a >= 124.0 && a <= 133.0);
        BOOL aIsLat = (a >= 33.0 && a <= 39.5);
        BOOL bIsLng = (b >= 124.0 && b <= 133.0);
        BOOL bIsLat = (b >= 33.0 && b <= 39.5);
        double lat = 0.0;
        double lng = 0.0;
        if (aIsLng && bIsLat) {
            lng = a; lat = b;
        } else if (bIsLng && aIsLat) {
            lng = b; lat = a;
        } else {
            continue;
        }
        // 소수점 5자리(약 1m)로 반올림해 JSON 크기를 줄입니다.
        [points addObject:@[@(round(lat * 1e5) / 1e5), @(round(lng * 1e5) / 1e5)]];
    }
    if (points.count == 0) { return @[]; }
    if (points.count <= maxPoints) { return [points copy]; }
    NSMutableArray<NSArray<NSNumber *> *> *sampled = [NSMutableArray arrayWithCapacity:maxPoints];
    double step = (double)(points.count - 1) / (double)(maxPoints - 1);
    NSInteger lastIndex = -1;
    for (NSUInteger i = 0; i < maxPoints; i++) {
        NSInteger idx = (NSInteger)llround(step * (double)i);
        if (idx < 0) { idx = 0; }
        if (idx >= (NSInteger)points.count) { idx = (NSInteger)points.count - 1; }
        if (idx == lastIndex) { continue; }
        [sampled addObject:points[(NSUInteger)idx]];
        lastIndex = idx;
    }
    if (lastIndex != (NSInteger)points.count - 1) {
        [sampled addObject:points[points.count - 1]];
    }
    return [sampled copy];
}

- (void)requestRouteOptionsToPlace:(KakaoNaviPlace *)place
                        viaPlaces:(NSArray<KakaoNaviPlace *> * _Nullable)viaPlaces
                       completion:(void (^)(NSArray<NSDictionary<NSString *, id> *> * _Nullable, NSString * _Nullable))completion {
    void (^finish)(NSArray *, NSString *) = ^(NSArray *options, NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) { completion(options, message); }
        });
    };
    if (!self.isInitialized) {
        finish(nil, @"카카오내비 SDK가 아직 준비되지 않았습니다. 설정에서 앱 키를 확인해 주세요.");
        return;
    }
    KNSDK *sdk = [KNSDK sharedInstance];
    if (sdk == nil) {
        finish(nil, @"KNSDK를 사용할 수 없습니다.");
        return;
    }

    KNPOI *startPoi = nil;
    KNPOI *goalPoi = nil;
    NSArray<KNPOI *> *viaPois = nil;
    NSString *prepareError = nil;
    if (![self prepareTripPoisForPlace:place
                             viaPlaces:viaPlaces
                              startPoi:&startPoi
                               goalPoi:&goalPoi
                              viaPois:&viaPois
                             errorText:&prepareError]) {
        finish(nil, prepareError ?: @"경로를 계산할 수 없습니다.");
        return;
    }

    [sdk makeTripWithStart:startPoi
                      goal:goalPoi
                      vias:(viaPois.count > 0 ? viaPois : nil)
                completion:^(KNError * _Nullable error, KNTrip * _Nullable trip) {
        if (error != nil || trip == nil) {
            finish(nil, error != nil ? [self messageForError:error] : @"경로를 만들지 못했습니다.");
            return;
        }
        // 테슬라 모델 Y(전기차) 기준 — 길안내 시작(beginGuidanceWithTrip:)과 같은 설정입니다.
        if (trip.routeConfig == nil) {
            trip.routeConfig = [[KNRouteConfiguration alloc] initWithCarType:KNCarType_1
                                                                        fuel:KNCarFuel_Electric
                                                                   useHipass:NO
                                                                       usage:KNCarUsage_Default];
        }
        // 5개 옵션을 같은 KNTrip 으로 순차 계산합니다. (KNRoute.totalDist=거리 m, totalTime=시간 s, totalCost=통행료 원)
        NSArray<NSDictionary<NSString *, id> *> *specs = @[
            @{@"key": @"rec",  @"priority": @(KNRoutePriority_Recommand), @"avoid": @(KNRouteAvoidOption_None)},
            @{@"key": @"fast", @"priority": @(KNRoutePriority_Time),      @"avoid": @(KNRouteAvoidOption_None)},
            @{@"key": @"wide", @"priority": @(KNRoutePriority_WideWay),   @"avoid": @(KNRouteAvoidOption_None)},
            @{@"key": @"free", @"priority": @(KNRoutePriority_Distance),  @"avoid": @(KNRouteAvoidOption_Fare)},
            @{@"key": @"hw",   @"priority": @(KNRoutePriority_HighWay),   @"avoid": @(KNRouteAvoidOption_None)},
        ];
        NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
        __block NSString *lastError = nil;
        __block NSInteger failCount = 0;
        __block void (^runNext)(NSInteger);
        runNext = ^(NSInteger idx) {
            if (idx >= (NSInteger)specs.count) {
                if (results.count > 0) {
                    finish([results copy], nil);
                } else {
                    finish(nil, lastError ?: @"경로를 계산하지 못했습니다.");
                }
                return;
            }
            NSDictionary<NSString *, id> *spec = specs[(NSUInteger)idx];
            NSString *key = spec[@"key"];
            KNRoutePriority priority = (KNRoutePriority)[spec[@"priority"] integerValue];
            SInt32 avoid = (SInt32)[spec[@"avoid"] integerValue];
            [trip routeWithPriority:priority
                       avoidOptions:avoid
                         completion:^(KNError * _Nullable routeError, NSArray<KNRoute *> * _Nullable routes) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (routeError == nil && routes.count > 0) {
                        KNRoute *route = routes.firstObject;
                        SInt32 dist = route.totalDist;
                        SInt32 time = route.totalTime;
                        SInt32 cost = route.totalCost;
                        // build-20: 세로 경로 선택 화면의 실제 지도(MKMapView)에 그릴 실제 경로 좌표.
                        // KNSDK KNRoute.routePolylineWGS84 (WGS84) 만 사용하며, 실패/빈 값이면 빈 배열입니다.
                        NSArray<NSArray<NSNumber *> *> *polyline = MyNvDownsampleRoutePolyline([route routePolylineWGS84], 140);
                        [results addObject:@{
                            @"key": key,
                            @"distanceM": @(MAX(0, dist)),
                            @"timeS": @(MAX(0, time)),
                            @"tollWon": @(MAX(-1, cost)),
                            @"polyline": polyline
                        }];
                    } else {
                        failCount += 1;
                        if (routeError != nil) { lastError = [self messageForError:routeError]; }
                        [self writeLog:[NSString stringWithFormat:@"경로 옵션 %@ 계산 실패: %@", key, lastError ?: @"경로 없음"]];
                    }
                    runNext(idx + 1);
                });
            }];
        };
        runNext(0);
    }];
}

- (void)startGuidanceToPlace:(KakaoNaviPlace *)place
                   viaPlaces:(NSArray<KakaoNaviPlace *> * _Nullable)viaPlaces
                    priority:(NSInteger)priority
                   avoidFare:(BOOL)avoidFare
                  completion:(void (^ _Nullable)(BOOL, NSString * _Nullable))completion {
    if (!self.isInitialized) {
        if (completion) { completion(NO, @"카카오내비 SDK가 아직 준비되지 않았습니다. 설정에서 앱 키를 확인해 주세요."); }
        return;
    }
    if (place == nil) {
        if (completion) { completion(NO, @"목적지 정보가 없습니다."); }
        return;
    }
    KNSDK *sdk = [KNSDK sharedInstance];
    if (sdk == nil) {
        if (completion) { completion(NO, @"KNSDK를 사용할 수 없습니다."); }
        return;
    }
    if (self.state == KakaoNaviBridgeStateGuiding || self.state == KakaoNaviBridgeStateRouting) {
        [self stopGuidance];
    }

    // 출발지: KNSDK GPS 최근 위치(KATEC) → 없으면 CoreLocation WGS84 변환값.
    IntPoint startPoint = IntPointMake(0, 0);
    BOOL hasStart = NO;
    KNGPSData *gps = sdk.sharedGpsManager.recentGpsData;
    if (gps != nil && gps.valid && gps.pos.x > 0 && gps.pos.y > 0) {
        startPoint = IntPointMake((SInt32)llround(gps.pos.x), (SInt32)llround(gps.pos.y));
        hasStart = YES;
    } else if (self.fallbackStartValid) {
        startPoint = [sdk convertWGS84ToKATECWithLongitude:self.fallbackLongitude latitude:self.fallbackLatitude];
        hasStart = (startPoint.x != 0 || startPoint.y != 0);
    }
    if (!hasStart) {
        if (completion) {
            completion(NO, @"현재 위치를 확인하지 못했습니다. 위치 권한을 허용하고 실외에서 잠시 뒤 다시 시도해 주세요.");
        }
        return;
    }

    // 목적지: KATEC 좌표가 없으면(Apple 지도 검색 결과 등) WGS84 → KATEC 로 직전에 변환합니다.
    NSInteger goalX = place.katecX;
    NSInteger goalY = place.katecY;
    if ((goalX == 0 || goalY == 0) && place.latitude != 0.0 && place.longitude != 0.0) {
        IntPoint converted = [sdk convertWGS84ToKATECWithLongitude:place.longitude latitude:place.latitude];
        if (converted.x != 0 || converted.y != 0) {
            goalX = converted.x;
            goalY = converted.y;
        }
    }
    if (goalX == 0 || goalY == 0) {
        [self setStateAndNotify:KakaoNaviBridgeStateReady message:nil];
        if (completion) { completion(NO, @"목적지 좌표를 확인하지 못했습니다. 다른 검색 결과를 선택해 주세요."); }
        return;
    }

    KNPOI *startPoi = [[KNPOI alloc] initWithName:@"현재 위치" x:startPoint.x y:startPoint.y];
    NSString *goalAddress = place.address.length > 0 ? place.address : @"";
    KNPOI *goalPoi = [[KNPOI alloc] initWithName:place.name
                                                x:(SInt32)goalX
                                                y:(SInt32)goalY
                                          address:goalAddress];

    // 경유지: WGS84 좌표를 KATEC 으로 변환해 KNPOI 로 만듭니다.
    NSMutableArray<KNPOI *> *viaPois = [NSMutableArray array];
    for (KakaoNaviPlace *v in viaPlaces) {
        if (v == nil) { continue; }
        NSInteger vx = v.katecX;
        NSInteger vy = v.katecY;
        if ((vx == 0 || vy == 0) && v.latitude != 0.0 && v.longitude != 0.0) {
            IntPoint convertedVia = [sdk convertWGS84ToKATECWithLongitude:v.longitude latitude:v.latitude];
            vx = convertedVia.x;
            vy = convertedVia.y;
        }
        if (vx == 0 || vy == 0) { continue; }
        NSString *viaName = v.name.length > 0 ? v.name : @"경유지";
        KNPOI *viaPoi = [[KNPOI alloc] initWithName:viaName
                                                  x:(SInt32)vx
                                                  y:(SInt32)vy
                                            address:(v.address.length > 0 ? v.address : @"")];
        [viaPois addObject:viaPoi];
    }

    [self setStateAndNotify:KakaoNaviBridgeStateRouting message:nil];

    [sdk makeTripWithStart:startPoi
                      goal:goalPoi
                      vias:(viaPois.count > 0 ? viaPois : nil)
                completion:^(KNError * _Nullable error, KNTrip * _Nullable trip) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error != nil || trip == nil) {
                NSString *msg = error != nil ? [self messageForError:error] : @"경로를 만들지 못했습니다.";
                [self setStateAndNotify:KakaoNaviBridgeStateReady message:nil];
                if (completion) { completion(NO, msg); }
                return;
            }
            [self beginGuidanceWithTrip:trip priority:priority avoidFare:avoidFare completion:completion];
        });
    }];
}

- (void)beginGuidanceWithTrip:(KNTrip *)trip
                     priority:(NSInteger)priority
                    avoidFare:(BOOL)avoidFare
                   completion:(void (^ _Nullable)(BOOL, NSString * _Nullable))completion {
    KNSDK *sdk = [KNSDK sharedInstance];
    KNDriveGuidance *guidance = sdk != nil ? (KNDriveGuidance *)[sdk sharedGuidance] : nil;
    if (guidance == nil) {
        [self setStateAndNotify:KakaoNaviBridgeStateReady message:nil];
        if (completion) { completion(NO, @"길안내 엔진을 가져오지 못했습니다."); }
        return;
    }

    // 테슬라 모델 Y(전기차) 기준 경로 설정.
    if (trip.routeConfig == nil) {
        trip.routeConfig = [[KNRouteConfiguration alloc] initWithCarType:KNCarType_1
                                                                    fuel:KNCarFuel_Electric
                                                               useHipass:NO
                                                                   usage:KNCarUsage_Default];
    }

    guidance.guideStateDelegate = self;
    guidance.locationGuideDelegate = self;
    guidance.routeGuideDelegate = self;
    guidance.safetyGuideDelegate = self;
    guidance.voiceGuideDelegate = self;
    guidance.citsGuideDelegate = self;

    KNRoutePriority routePriority = KNRoutePriority_Recommand;
    switch (priority) {
        case 1: routePriority = KNRoutePriority_Time; break;
        case 2: routePriority = KNRoutePriority_Distance; break;
        case 3: routePriority = KNRoutePriority_HighWay; break;
        case 4: routePriority = KNRoutePriority_WideWay; break;
        case 5: routePriority = KNRoutePriority_Preferred; break;
        default: routePriority = KNRoutePriority_Recommand; break;
    }
    SInt32 avoidOption = avoidFare ? (SInt32)KNRouteAvoidOption_Fare : (SInt32)KNRouteAvoidOption_None;

    KNNaviView *naviView = [[KNNaviView alloc] initWithGuidance:guidance
                                                           trip:trip
                                                    routeOption:routePriority
                                                    avoidOption:avoidOption];
    naviView.guideStateDelegate = self;
    naviView.stateDelegate = self;
    // 가로(주행) 클러스터는 아이폰 시스템 테마(라이트 모드)와 무관하게 항상 다크 모드 고정.
    // KNNaviView 다크 모드를 강제로 켜서 지도 타일·경로선이 항상 야간 테마로 렌더링되게 합니다.
    // (KNSDK 에 다크/라이트 전환 API 가 있어도 여기서는 절대 라이트로 바꾸지 않습니다.)
    [naviView useDarkMode:YES];
    [naviView sndVolume:0.8f];
    [naviView fuelType:KNCarFuel_Electric];
    [naviView carType:KNCarType_1];

    self.currentTrip = trip;
    self.naviView = naviView;
    self.lastLocation = nil;
    self.currentCamera = nil;
    self.lastRouteGuide = nil;
    self.currentDirection = nil;
    self.nextDirection = nil;
    self.currentLane = nil;

    // v3 클러스터: 카카오내비 내장 HUD(파란 TBT 패널·하단 바·메뉴·속도/단속 표지 등)는 숨기고
    // 지도(경로선·자차·지도 이동/확대)만 남깁니다.
    [self hideBuiltInOverlays];
    dispatch_async(dispatch_get_main_queue(), ^{ [self hideBuiltInOverlays]; });

    [self setStateAndNotify:KakaoNaviBridgeStateGuiding message:nil];
    if ([self.delegate respondsToSelector:@selector(bridgeDidAttachNaviView:)]) {
        [self.delegate bridgeDidAttachNaviView:naviView];
    }
    if (completion) { completion(YES, nil); }
}

- (void)stopGuidance {
    if (self.isInitialized) {
        KNSDK *sdk = [KNSDK sharedInstance];
        KNDriveGuidance *guidance = sdk != nil ? (KNDriveGuidance *)[sdk sharedGuidance] : nil;
        if (guidance != nil) {
            // 종료 중 콜백은 받지 않도록 델리게이트를 먼저 해제합니다.
            guidance.guideStateDelegate = nil;
            guidance.locationGuideDelegate = nil;
            guidance.routeGuideDelegate = nil;
            guidance.safetyGuideDelegate = nil;
            guidance.voiceGuideDelegate = nil;
            guidance.citsGuideDelegate = nil;
            [guidance stop];
        }
    }
    [self teardownNaviView];
}

- (void)teardownNaviView {
    KNSDK *sdk = [KNSDK sharedInstance];
    KNDriveGuidance *guidance = sdk != nil ? (KNDriveGuidance *)[sdk sharedGuidance] : nil;
    if (guidance != nil) {
        guidance.guideStateDelegate = nil;
        guidance.locationGuideDelegate = nil;
        guidance.routeGuideDelegate = nil;
        guidance.safetyGuideDelegate = nil;
        guidance.voiceGuideDelegate = nil;
        guidance.citsGuideDelegate = nil;
    }

    if (self.naviView != nil) {
        KNNaviView *nv = (KNNaviView *)self.naviView;
        nv.guideStateDelegate = nil;
        nv.stateDelegate = nil;
        [nv pauseView];
        [nv releaseView];
        [nv removeFromSuperview];
        self.naviView = nil;
        if ([self.delegate respondsToSelector:@selector(bridgeDidDetachNaviView)]) {
            [self.delegate bridgeDidDetachNaviView];
        }
    }

    self.currentTrip = nil;
    self.lastLocation = nil;
    self.currentCamera = nil;
    self.lastRouteGuide = nil;
    self.currentDirection = nil;
    self.nextDirection = nil;
    self.currentLane = nil;
    self.nativeCurrentLocationButton = nil;
    self.nativeRouteSummaryCard = nil;
    self.nativeRouteSummaryCardName = nil;
    if (self.nativeLocButtonHidden) {
        self.nativeLocButtonHidden = NO;
        if ([self.delegate respondsToSelector:@selector(bridgeDidChangeNativeLocButtonHidden:)]) {
            [self.delegate bridgeDidChangeNativeLocButtonHidden:NO];
        }
    }

    if (self.state == KakaoNaviBridgeStateGuiding || self.state == KakaoNaviBridgeStateRouting) {
        [self setStateAndNotify:(self.isInitialized ? KakaoNaviBridgeStateReady : KakaoNaviBridgeStateIdle) message:nil];
    }
    [self notifyCameraInfo:@{@"active": @NO}];
    [self notifySpeed:0];
    [self notifyRouteInfoWithDistance:0 time:0 elapsed:0];
    [self notifyTurnGuide:nil];
}

#pragma mark - Built-in overlay masking (v3 cluster)

- (void)hideBuiltInOverlays {
    if (self.naviView == nil) { return; }
    KNNaviView *nv = (KNNaviView *)self.naviView;
    UIView *mapView = nv.mapView;
    if (mapView == nil) { return; }
    for (UIView *sub in nv.subviews) {
        // 지도(mapView) 자체와 mapView 를 감싸는 조상 뷰만 남기고 나머지 내장 HUD(1·2차 TBT 패널,
        // 하단 바, 메뉴, 속도·단속 표지, 팝업 등)는 모두 숨깁니다.
        BOOL hostsMap = (sub == mapView) || [mapView isDescendantOfView:sub];
        if (hostsMap) {
            if (sub.hidden) { sub.hidden = NO; }
            continue;
        }
        if (!sub.hidden) { sub.hidden = YES; }
        if (sub.userInteractionEnabled) { sub.userInteractionEnabled = NO; }
    }
    if (mapView.superview == nv && mapView.hidden) {
        mapView.hidden = NO;
    }
    // 지도(mapView) 안에 자체 버튼으로 붙어 있는 카카오 "현위치로" 버튼은
    // 공개 숨김 옵션이 없어서, 라벨 문구로 찾아 숨깁니다. (배터리·주행거리 HUD 와 겹침 방지)
    BOOL hidCurrentLocationButton = [self hideNativeCurrentLocationButtonsInView:nv depth:0];
    if (hidCurrentLocationButton != self.nativeLocButtonHidden) {
        self.nativeLocButtonHidden = hidCurrentLocationButton;
        if ([self.delegate respondsToSelector:@selector(bridgeDidChangeNativeLocButtonHidden:)]) {
            [self.delegate bridgeDidChangeNativeLocButtonHidden:hidCurrentLocationButton];
        }
    }
    // build-20: 우하단 흰색 카카오 경로 요약/비교 카드(예: "16분 · 9.5km · 3,100원")를 숨깁니다.
    // 지도(mapView)·마커·3D 버튼·경로선은 건드리지 않고, 해당 카드만 숨깁니다.
    [self hideRouteSummaryCardsInView:nv depth:0];
}

#pragma mark - Route summary / compare card masking (build-20)

/// 가로 주행 화면 우하단에 뜨는 카카오 내장 흰색 카드(경로 요약/비교)인지 클래스 이름으로 판별합니다.
/// - KNSDK 1.12.22 ObjC 클래스 목록에서 확인: KNDestInfoView / KNDestInfoCellView (현재경로·대안경로 요약),
///   KNMultiRouteView (다중 경로 요약 팝업), KNRouteChangeView (경로 변경 카드).
- (BOOL)viewIsRouteSummaryCardClass:(UIView *)view {
    if (view == nil) { return NO; }
    static NSSet<NSString *> *names = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = [NSSet setWithArray:@[@"KNDestInfoView", @"KNDestInfoCellView", @"KNMultiRouteView", @"KNRouteChangeView"]];
    });
    for (Class cls = [view class]; cls != nil && cls != [UIView class]; cls = [cls superclass]) {
        NSString *name = NSStringFromClass(cls);
        if (name.length > 0 && [names containsObject:name]) { return YES; }
    }
    return NO;
}

- (void)collectTextsInView:(UIView *)view into:(NSMutableArray<NSString *> *)texts depth:(NSInteger)depth {
    if (view == nil || depth > 5 || texts.count >= 48) { return; }
    if (view.accessibilityLabel.length > 0) { [texts addObject:view.accessibilityLabel]; }
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        if (label.text.length > 0) { [texts addObject:label.text]; }
    } else if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        if (button.currentTitle.length > 0) { [texts addObject:button.currentTitle]; }
        if (button.titleLabel.text.length > 0) { [texts addObject:button.titleLabel.text]; }
    }
    for (UIView *sub in view.subviews) {
        [self collectTextsInView:sub into:texts depth:depth + 1];
    }
}

/// 흰 배경 소형 카드 안에 "N분" + "N.Nkm" + "N원" 텍스트가 함께 있는지로 경로 요약 카드를 판별합니다.
/// (지도 자체·3D 버튼("3D")·현위치로 버튼("현위치로")·풀스크린 컨테이너는 크기/문구 조건에서 제외됩니다.)
- (BOOL)viewLooksLikeRouteSummaryCard:(UIView *)view {
    if (view == nil || view.hidden) { return NO; }
    if (self.naviView != nil && view == ((KNNaviView *)self.naviView).mapView) { return NO; }
    CGSize size = view.bounds.size;
    if (size.width <= 0 || size.height <= 0) { return NO; }
    if (size.width > 420.0 || size.height > 220.0) { return NO; }
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    [self collectTextsInView:view into:texts depth:0];
    if (texts.count == 0) { return NO; }
    BOOL hasMinute = NO;
    BOOL hasKm = NO;
    BOOL hasWon = NO;
    BOOL has3D = NO;
    for (NSString *text in texts) {
        if ([text containsString:@"현위치로"] || [text containsString:@"내 위치"]) { return NO; }
        if ([text rangeOfString:@"분"].location != NSNotFound) { hasMinute = YES; }
        if ([text rangeOfString:@"km" options:NSCaseInsensitiveSearch].location != NSNotFound) { hasKm = YES; }
        if ([text rangeOfString:@"원"].location != NSNotFound) { hasWon = YES; }
        if ([text rangeOfString:@"3D"].location != NSNotFound) { has3D = YES; }
    }
    if (has3D) { return NO; }
    return hasMinute && hasKm && hasWon;
}

/// KNNaviView 하위 트리에서 카카오 내장 경로 요약/비교 카드만 찾아 숨깁니다. (지도·마커·3D 버튼·경로선 보존)
/// - 클래스 이름 우선, 없으면 "분 + km + 원" 텍스트를 가진 소형 카드 휴리스틱.
/// - 카드를 감싸는 작은 래퍼가 있으면 그 래퍼까지 숨겨 배경 테두리가 남지 않게 합니다. (mapView 자체는 절대 숨기지 않음)
- (BOOL)hideRouteSummaryCardsInView:(UIView *)view depth:(NSInteger)depth {
    if (view == nil || depth > 16) { return NO; }
    UIView *mapView = (self.naviView != nil) ? ((KNNaviView *)self.naviView).mapView : nil;
    if (self.naviView != nil && view != self.naviView && view != mapView) {
        if ([self viewIsRouteSummaryCardClass:view] || [self viewLooksLikeRouteSummaryCard:view]) {
            UIView *target = view;
            while (target.superview != nil && target.superview != self.naviView && target.superview != mapView) {
                UIView *parent = target.superview;
                CGSize parentSize = parent.bounds.size;
                if (parentSize.width <= 0 || parentSize.height <= 0) { break; }
                if (parentSize.width > 460.0 || parentSize.height > 260.0) { break; }
                if (parent.hidden) { break; }
                target = parent;
            }
            BOOL wasHidden = target.hidden;
            if (!target.hidden) { target.hidden = YES; }
            // build-22: 카카오가 다시 켜도 깜빡이지 않도록 alpha 0 · 터치 불가까지 함께 걸어 둡니다.
            if (target.alpha != 0.0) { target.alpha = 0.0; }
            if (target.userInteractionEnabled) { target.userInteractionEnabled = NO; }
            self.nativeRouteSummaryCard = target;
            NSString *className = NSStringFromClass([view class]);
            if (!wasHidden && className.length > 0 && ![self.nativeRouteSummaryCardName isEqualToString:className]) {
                self.nativeRouteSummaryCardName = className;
                [self writeLog:[NSString stringWithFormat:@"카카오 내장 경로 요약 카드 숨김: %@", className]];
            }
            return YES;
        }
    }
    BOOL hidAny = NO;
    for (UIView *sub in view.subviews) {
        if ([self hideRouteSummaryCardsInView:sub depth:depth + 1]) { hidAny = YES; }
    }
    return hidAny;
}

- (BOOL)viewLooksLikeCurrentLocationButton:(UIView *)view {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    if (view.accessibilityLabel.length > 0) { [texts addObject:view.accessibilityLabel]; }
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        if (button.currentTitle.length > 0) { [texts addObject:button.currentTitle]; }
        if (button.titleLabel.text.length > 0) { [texts addObject:button.titleLabel.text]; }
    } else if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        if (label.text.length > 0) { [texts addObject:label.text]; }
    }
    for (NSString *text in texts) {
        if ([text containsString:@"현위치로"] || [text containsString:@"내 위치"] || [text containsString:@"현재 위치로"]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)hideNativeCurrentLocationButtonsInView:(UIView *)view depth:(NSInteger)depth {
    if (view == nil || depth > 12) { return NO; }
    BOOL hidAny = NO;
    for (UIView *sub in view.subviews) {
        if ([self viewLooksLikeCurrentLocationButton:sub]) {
            // 라벨만 숨기면 버튼 배경이 남으므로 작은 컨트롤 조상까지 함께 숨깁니다.
            UIView *target = sub;
            while (target.superview != nil && target.superview != view &&
                   target.superview.bounds.size.width > 0 && target.superview.bounds.size.width < 260 &&
                   target.superview.bounds.size.height > 0 && target.superview.bounds.size.height < 90) {
                target = target.superview;
            }
            if (target != view) {
                if (!target.hidden) { target.hidden = YES; }
                // build-22: 카카오내비는 지도를 드래그하면 이 버튼의 isHidden 을 다시 NO 로 켭니다.
                // 우리 0.3초 가드 루프가 다시 숨길 때까지 하얀 버튼이 한두 프레임 깜빡이므로,
                // hidden 과 함께 alpha 0 · 터치 불가까지 걸어 두어 다시 켜져도 화면에 보이지 않게 합니다.
                // (숨겨 둔 원본 버튼은 recenterMap 의 sendActionsForControlEvents: 로 그대로 누릅니다.)
                if (target.alpha != 0.0) { target.alpha = 0.0; }
                if (target.userInteractionEnabled) { target.userInteractionEnabled = NO; }
                self.nativeCurrentLocationButton = target;
                hidAny = YES;
                continue;
            }
        }
        if ([self hideNativeCurrentLocationButtonsInView:sub depth:depth + 1]) {
            hidAny = YES;
        }
    }
    return hidAny;
}

#pragma mark - Recenter ("현위치로")

/// 라벨이 "현위치로"인 버튼(또는 그 라벨을 품은 UIControl)을 찾습니다.
- (UIControl *)currentLocationControlInView:(UIView *)view depth:(NSInteger)depth {
    if (view == nil || depth > 12) { return nil; }
    for (UIView *sub in view.subviews) {
        if ([self viewLooksLikeCurrentLocationButton:sub]) {
            UIView *candidate = sub;
            while (candidate != nil && candidate != view) {
                if ([candidate isKindOfClass:[UIControl class]]) {
                    return (UIControl *)candidate;
                }
                candidate = candidate.superview;
            }
        }
        UIControl *found = [self currentLocationControlInView:sub depth:depth + 1];
        if (found != nil) { return found; }
    }
    return nil;
}

- (void)recenterMap {
    KNNaviView *nv = (KNNaviView *)self.naviView;
    if (nv == nil) {
        [self writeLog:@"현위치로: 길안내 중이 아니라 되돌릴 지도가 없습니다"];
        return;
    }
    KNNaviMapView *mapView = nv.mapView;

    // 1) 숨겨 둔 카카오 원본 "현위치로" 버튼이 UIControl 이면 실제 터치 이벤트를 그대로 보냅니다.
    UIControl *nativeControl = [self currentLocationControlInView:nv depth:0];
    if (nativeControl == nil) {
        UIView *candidate = self.nativeCurrentLocationButton;
        while (candidate != nil && candidate != nv) {
            if ([candidate isKindOfClass:[UIControl class]]) {
                nativeControl = (UIControl *)candidate;
                break;
            }
            candidate = candidate.superview;
        }
    }
    BOOL firedNativeButton = NO;
    if (nativeControl != nil) {
        [nativeControl sendActionsForControlEvents:UIControlEventTouchUpInside];
        firedNativeButton = YES;
    }

    // 2) 원본 버튼이 제스처 기반이거나 찾지 못해도 확실히 돌아오도록 KNNaviMapView 의 내부
    //    현위치 복귀 API 를 함께 호출합니다. (지도 이동 상태를 먼저 풀고 → 현위치 시점으로 이동)
    BOOL calledMapAPI = NO;
    if ([mapView respondsToSelector:@selector(mapStateNone)]) {
        [mapView mapStateNone];
    }
    if ([mapView respondsToSelector:@selector(goToCurPos)]) {
        [mapView goToCurPos];
        calledMapAPI = YES;
    } else if ([nv respondsToSelector:@selector(goToCurPos)]) {
        [nv goToCurPos];
        calledMapAPI = YES;
    }

    [self writeLog:[NSString stringWithFormat:@"현위치로 복귀 요청 (nativeButton=%@, mapAPI=%@)",
                    firedNativeButton ? @"YES" : @"NO", calledMapAPI ? @"YES" : @"NO"]];
}

#pragma mark - Turn-by-turn / lane guide

- (void)notifyTurnGuide:(nullable NSDictionary<NSString *, id> *)info {
    if (![self.delegate respondsToSelector:@selector(bridgeDidUpdateTurnGuide:)]) { return; }
    if (info == nil) {
        [self.delegate bridgeDidUpdateTurnGuide:@{@"rgCode": @(-1), @"distanceM": @(-1), @"lanes": @[]}];
    } else {
        [self.delegate bridgeDidUpdateTurnGuide:info];
    }
}

- (nullable NSString *)firstNonEmptyString:(nullable NSArray<NSString *> *)strings {
    if (![strings isKindOfClass:[NSArray class]]) { return nil; }
    for (id item in strings) {
        if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) {
            return (NSString *)item;
        }
    }
    return nil;
}

- (void)publishTurnGuide {
    KNDirection *cur = self.currentDirection;
    KNDirection *nxt = self.nextDirection;
    KNLane *lane = self.currentLane;

    NSInteger rgCode = -1;
    NSInteger distanceM = -1;
    NSInteger laneDistanceM = -1;
    NSInteger nextRgCode = -1;
    NSInteger nextDistanceM = -1;
    NSString *nodeName = @"";
    NSString *directionName = @"";
    NSString *roadName = @"";
    NSString *nextNodeName = @"";
    NSString *nextDirectionName = @"";

    if (cur != nil) {
        rgCode = (NSInteger)cur.rgCode;
        nodeName = cur.nodeName.length > 0 ? cur.nodeName : @"";
        NSString *dir = [self firstNonEmptyString:cur.directionNames];
        directionName = dir != nil ? dir : @"";
        if (self.lastLocation != nil && cur.location != nil) {
            distanceM = (NSInteger)[self.lastLocation distToLocation:cur.location];
        }
        if (cur.location.roadName.length > 0) { roadName = cur.location.roadName; }
    }
    if (roadName.length == 0 && self.lastLocation.roadName.length > 0) {
        roadName = self.lastLocation.roadName;
    }
    if (nxt != nil) {
        nextRgCode = (NSInteger)nxt.rgCode;
        nextNodeName = nxt.nodeName.length > 0 ? nxt.nodeName : @"";
        NSString *nextDir = [self firstNonEmptyString:nxt.directionNames];
        nextDirectionName = nextDir != nil ? nextDir : @"";
        if (self.lastLocation != nil && nxt.location != nil) {
            nextDistanceM = (NSInteger)[self.lastLocation distToLocation:nxt.location];
        }
    }

    NSMutableArray<NSDictionary<NSString *, id> *> *laneItems = [NSMutableArray array];
    if (lane != nil) {
        if (self.lastLocation != nil && lane.location != nil) {
            laneDistanceM = (NSInteger)[self.lastLocation distToLocation:lane.location];
        }
        for (KNLane_LaneInfo *item in lane.laneInfos) {
            if (![item isKindOfClass:[KNLane_LaneInfo class]]) { continue; }
            [laneItems addObject:@{
                @"turnType": @(item.turnType),
                @"pocketType": @(item.pocketType),
                @"busType": @(item.busType),
                @"facilityType": @(item.facilityType),
                @"highlightType": @(item.highlightType),
                @"suggest": @(item.suggest),
                @"colorType": @(item.colorType)
            }];
        }
    }

    NSDictionary<NSString *, id> *info = @{
        @"rgCode": @(rgCode),
        @"distanceM": @(MAX(-1, distanceM)),
        @"nodeName": nodeName,
        @"directionName": directionName,
        @"roadName": roadName,
        @"laneDistanceM": @(MAX(-1, laneDistanceM)),
        @"nextRgCode": @(nextRgCode),
        @"nextNodeName": nextNodeName,
        @"nextDirectionName": nextDirectionName,
        @"nextDistanceM": @(MAX(-1, nextDistanceM)),
        @"lanes": laneItems
    };
    [self notifyTurnGuide:info];
}

#pragma mark - Notifications to Swift

- (void)setStateAndNotify:(KakaoNaviBridgeState)state message:(nullable NSString *)message {
    BOOL changed = (self.state != state);
    self.state = state;
    if (changed || message != nil) {
        if ([self.delegate respondsToSelector:@selector(bridgeDidChangeState:message:)]) {
            [self.delegate bridgeDidChangeState:state message:message];
        }
    }
}

- (void)notifySpeed:(NSInteger)speedKph {
    if ([self.delegate respondsToSelector:@selector(bridgeDidUpdateLocationSpeed:)]) {
        [self.delegate bridgeDidUpdateLocationSpeed:speedKph];
    }
}

- (void)notifyCameraInfo:(NSDictionary<NSString *, id> *)info {
    if ([self.delegate respondsToSelector:@selector(bridgeDidUpdateCameraInfo:)]) {
        [self.delegate bridgeDidUpdateCameraInfo:info];
    }
}

- (void)notifyRouteInfoWithDistance:(NSInteger)distanceM time:(NSInteger)timeS elapsed:(NSInteger)elapsedM {
    if ([self.delegate respondsToSelector:@selector(bridgeDidUpdateRouteInfo:)]) {
        [self.delegate bridgeDidUpdateRouteInfo:@{@"distanceM": @(distanceM), @"timeS": @(timeS), @"elapsedDistM": @(elapsedM)}];
    }
}

- (void)writeLog:(NSString *)message {
    if ([self.delegate respondsToSelector:@selector(bridgeDidLog:)]) {
        [self.delegate bridgeDidLog:message];
    }
}

- (NSString *)messageForError:(nullable KNError *)error {
    if (error == nil) { return @"알 수 없는 오류"; }
    NSString *msg = error.msg.length > 0 ? error.msg : @"오류";
    NSString *code = error.code.length > 0 ? error.code : @"?";
    if (error.tagMsg.length > 0 && ![error.tagMsg isEqualToString:msg]) {
        return [NSString stringWithFormat:@"%@ (%@ · %@)", msg, error.tagMsg, code];
    }
    return [NSString stringWithFormat:@"%@ (%@)", msg, code];
}

#pragma mark - Camera (safety) processing

- (void)processSafeties:(nullable NSArray<__kindof KNSafety *> *)safeties {
    KNSafety_Camera *found = nil;
    if ([safeties isKindOfClass:[NSArray class]]) {
        for (KNSafety *safety in safeties) {
            if (![safety isKindOfClass:[KNSafety class]]) { continue; }
            if (safety.passed) { continue; }
            KNSafetyType type = [safety safetyType];
            if (type == KNSafetyType_Camera || type == KNSafetyType_Section) {
                if ([safety isKindOfClass:[KNSafety_Camera class]]) {
                    KNSafety_Camera *camera = (KNSafety_Camera *)safety;
                    if (camera.speedLimit > 0) {
                        found = camera;
                        break;
                    }
                }
            }
        }
    }
    self.currentCamera = found;
    if (found == nil) {
        [self notifyCameraInfo:@{@"active": @NO}];
        return;
    }
    NSInteger distance = -1;
    if (self.lastLocation != nil && found.location != nil) {
        distance = (NSInteger)[self.lastLocation distToLocation:found.location];
    }
    [self notifyCamera:found distance:distance];
}

- (void)notifyCamera:(KNSafety_Camera *)camera distance:(NSInteger)distance {
    if (camera == nil) {
        [self notifyCameraInfo:@{@"active": @NO}];
        return;
    }
    NSMutableDictionary<NSString *, id> *info = [NSMutableDictionary dictionary];
    info[@"active"] = @YES;
    info[@"limit"] = @(camera.speedLimit);
    info[@"overspeed"] = @(camera.onViolation);
    info[@"distanceM"] = @(distance);
    info[@"variable"] = @(camera.isVariableSpeedLimit);
    info[@"kind"] = [self kindTextForCamera:camera];
    if ([camera isKindOfClass:[KNSafety_Section class]]) {
        KNSafety_Section *section = (KNSafety_Section *)camera;
        info[@"sectionAverage"] = @(section.sectionAvrSpeed);
        info[@"remainTime"] = @(section.remainTimeToCutline);
    }
    [self notifyCameraInfo:info];
}

- (NSString *)kindTextForCamera:(KNSafety_Camera *)camera {
    if ([camera isKindOfClass:[KNSafety_Section class]]) { return @"구간단속"; }
    KNSafetyCode code = camera.code;
    if (code == KNSafetyCode_SpeedViolationSection ||
        code == KNSafetyCode_SpeedViolationSectionHalf ||
        code == KNSafetyCode_SpeedViolationSectionInCamera ||
        code == KNSafetyCode_SpeedViolationSectionOutCamera ||
        code == KNSafetyCode_SpeedViolationSectionInOnlyCamera ||
        code == KNSafetyCode_SpeedViolationSectionOutOnlyCamera) {
        return @"구간단속";
    }
    if (code == KNSafetyCode_MovableSpeedViolationCamera) { return @"이동식 단속"; }
    if (code == KNSafetyCode_SignalAndSpeedViolationCamera ||
        code == KNSafetyCode_SignalViolationCamera ||
        code == KNSafetyCode_SignalAndSpeedViolationBackwardCamera) {
        return @"신호·과속 단속";
    }
    return @"단속카메라";
}

- (void)notifyCameraDistanceUpdate {
    if (self.currentCamera == nil) { return; }
    NSInteger distance = -1;
    if (self.lastLocation != nil && self.currentCamera.location != nil) {
        distance = (NSInteger)[self.lastLocation distToLocation:self.currentCamera.location];
    }
    [self notifyCamera:self.currentCamera distance:distance];
}

#pragma mark - KNGuidance_GuideStateDelegate

- (void)guidanceGuideStarted:(KNGuidance *)aGuidance {
    [self writeLog:@"길안내를 시작했습니다."];
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidanceGuideStarted:aGuidance];
    }
    [self setStateAndNotify:KakaoNaviBridgeStateGuiding message:nil];
}

- (void)guidanceCheckingRouteChange:(KNGuidance *)aGuidance {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidanceCheckingRouteChange:aGuidance];
    }
}

- (void)guidanceOutOfRoute:(KNGuidance *)aGuidance {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidanceOutOfRoute:aGuidance];
    }
}

- (void)guidanceRouteUnchanged:(KNGuidance *)aGuidance {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidanceRouteUnchanged:aGuidance];
    }
}

- (void)guidance:(KNGuidance *)aGuidance routeUnchangedWithError:(KNError *)aError {
    [self writeLog:[NSString stringWithFormat:@"경로 확인 오류: %@", [self messageForError:aError]]];
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance routeUnchangedWithError:aError];
    }
}

- (void)guidanceRouteChanged:(KNGuidance *)aGuidance {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidanceRouteChanged:aGuidance];
    }
}

// KNGuidance_GuideStateDelegate 프로토콜의 정식 선택자.
- (void)guidanceRouteChanged:(KNGuidance *)aGuidance
                   fromRoute:(KNRoute *)aFromRoute
                fromLocation:(KNLocation *)aFromLocation
                     toRoute:(KNRoute *)aToRoute
                  toLocation:(KNLocation *)aToLocation
                      reason:(KNGuideRouteChangeReason)aChangeReason {
    [self guidanceRouteChanged:aGuidance];
}

- (void)guidanceGuideEnded:(KNGuidance *)aGuidance {
    [self writeLog:@"길안내가 종료되었습니다."];
    // v3 클러스터에서는 카카오내비 내장 도착 팝업(하위 뷰)을 숨기므로, 안내 종료 시
    // naviView 에 넘기지 않고 바로 정리한 뒤 Swift 쪽에 종료를 알립니다.
    [self teardownNaviView];
    if ([self.delegate respondsToSelector:@selector(bridgeDidEndGuidance)]) {
        [self.delegate bridgeDidEndGuidance];
    }
}

- (void)guidance:(KNGuidance *)aGuidance
  didUpdateRoutes:(NSArray<KNRoute *> *)aRoutes
   multiRouteInfo:(KNMultiRouteInfo * _Nullable)aMultiRouteInfo {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateRoutes:aRoutes multiRouteInfo:aMultiRouteInfo];
    }
}

- (void)guidance:(KNGuidance *)aGuidance didUpdateIndoorRoute:(KNRoute * _Nullable)aRoute {
    if (aRoute != nil && self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateIndoorRoute:aRoute];
    }
}

#pragma mark - KNGuidance_LocationGuideDelegate

- (void)guidance:(KNGuidance *)aGuidance didUpdateLocation:(KNGuide_Location *)aLocationGuide {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateLocation:aLocationGuide];
    }
    if (aLocationGuide.location != nil) {
        self.lastLocation = aLocationGuide.location;
    } else if (aLocationGuide.locationForPrimaryRoute != nil) {
        self.lastLocation = aLocationGuide.locationForPrimaryRoute;
    }
    [self hideBuiltInOverlays];
    [self publishTurnGuide];

    KNGPSData *gps = aLocationGuide.gpsMatched != nil ? aLocationGuide.gpsMatched : aLocationGuide.gpsOrigin;
    if (gps != nil) {
        [self notifySpeed:(NSInteger)MAX(0, gps.speed)];
    }

    KNTrip *trip = aGuidance.trip != nil ? aGuidance.trip : self.currentTrip;
    if (trip != nil) {
        SInt32 remainDist = [trip remainDist];
        SInt32 remainTime = [trip remainTime];
        SInt32 elapsedDist = [trip elapsedDist];
        [self notifyRouteInfoWithDistance:(NSInteger)MAX(0, remainDist) time:(NSInteger)MAX(0, remainTime) elapsed:(NSInteger)MAX(0, elapsedDist)];
    }
    [self notifyCameraDistanceUpdate];
}

#pragma mark - KNGuidance_RouteGuideDelegate

- (void)guidance:(KNGuidance *)aGuidance didUpdateRouteGuide:(KNGuide_Route *)aRouteGuide {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateRouteGuide:aRouteGuide];
    }
    [self hideBuiltInOverlays];
    self.lastRouteGuide = aRouteGuide;
    self.currentDirection = aRouteGuide.curDirection;
    self.nextDirection = aRouteGuide.nextDirection;
    self.currentLane = aRouteGuide.lane;
    [self publishTurnGuide];
}

#pragma mark - KNGuidance_SafetyGuideDelegate

- (void)guidance:(KNGuidance *)aGuidance didUpdateSafetyGuide:(KNGuide_Safety *)aSafetyGuide {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateSafetyGuide:aSafetyGuide];
    }
    [self hideBuiltInOverlays];
    [self processSafeties:aSafetyGuide.safetiesOnGuide];
}

- (void)guidance:(KNGuidance *)aGuidance didUpdateAroundSafeties:(NSArray<__kindof KNSafety *> *)aSafeties {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateAroundSafeties:aSafeties];
    }
    KNGuide_Safety *safetyGuide = aGuidance.safetyGuide;
    if (safetyGuide != nil && safetyGuide.safetiesOnGuide.count > 0) {
        [self processSafeties:safetyGuide.safetiesOnGuide];
    } else {
        [self processSafeties:aSafeties];
    }
}

#pragma mark - KNGuidance_VoiceGuideDelegate

- (BOOL)guidance:(KNGuidance *)aGuidance
    shouldPlayVoiceGuide:(KNGuide_Voice *)aVoiceGuide
       replaceSndData:(NSData **)aNewData {
    if (self.naviView != nil) {
        return [(KNNaviView *)self.naviView guidance:aGuidance shouldPlayVoiceGuide:aVoiceGuide replaceSndData:aNewData];
    }
    return YES;
}

- (void)guidance:(KNGuidance *)aGuidance willPlayVoiceGuide:(KNGuide_Voice *)aVoiceGuide {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance willPlayVoiceGuide:aVoiceGuide];
    }
}

- (void)guidance:(KNGuidance *)aGuidance didFinishPlayVoiceGuide:(KNGuide_Voice *)aVoiceGuide {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didFinishPlayVoiceGuide:aVoiceGuide];
    }
}

#pragma mark - KNGuidance_CitsGuideDelegate

- (void)guidance:(KNGuidance *)aGuidance didUpdateCitsGuide:(KNGuide_Cits *)aCitsGuide {
    if (self.naviView != nil) {
        [(KNNaviView *)self.naviView guidance:aGuidance didUpdateCitsGuide:aCitsGuide];
    }
}

#pragma mark - KNNaviView_GuideStateDelegate

- (void)naviViewGuideEnded:(KNNaviView *)aNaviView {
    [self writeLog:@"내비 화면이 닫혔습니다."];
    [self teardownNaviView];
    if ([self.delegate respondsToSelector:@selector(bridgeDidEndGuidance)]) {
        [self.delegate bridgeDidEndGuidance];
    }
}

- (void)naviViewGuideState:(KNGuideState)aGuideState {
    if (aGuideState == KNGuideState_OnRouteGuide) {
        [self setStateAndNotify:KakaoNaviBridgeStateGuiding message:nil];
    }
}

#pragma mark - KNNaviView_StateDelegate

- (void)naviViewDidUpdateSndVolume:(float)aVolume {
}

- (void)naviViewDidUpdateUseDarkMode:(BOOL)aDarkMode {
}

- (void)naviViewDidUpdateMapCameraMode:(MapViewCameraMode)aMapViewCameraMode {
}

- (void)naviViewDidMenuItemWithId:(int)aId toggle:(BOOL)aToggle {
}

- (void)naviViewScreenState:(KNNaviViewState)aKNNaviViewState {
}

- (void)naviViewPopupOpenCheck:(BOOL)aOpen {
}

- (void)naviViewIsArrival:(BOOL)aIsArrival {
}

#pragma mark - KNSDKDelegate

- (void)knsdkFoundUnfinishedTrip:(KNTrip *)aTrip priority:(KNRoutePriority)aPriority avoidOptios:(SInt32)aAvoidOptions {
    [self writeLog:@"이전 주행 기록이 남아 있습니다."];
}

- (void)knsdkNeedsLocationAuthorization {
    [self writeLog:@"위치 권한이 필요합니다."];
    if ([self.delegate respondsToSelector:@selector(bridgeNeedsLocationAuthorization)]) {
        [self.delegate bridgeNeedsLocationAuthorization];
    }
}

@end
