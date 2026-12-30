//
//  TeslaCluster-Bridging-Header.h
//  Swift에서 Objective-C 기반 카카오내비 iOS UI SDK(KNSDK)를 사용하기 위한 브리징 헤더.
//
//  공식 안내(developers.kakaomobility.com > 시작하기 (iOS UI SDK) > Swift 프로젝트에서 Objective-C 연동하기):
//  Swift 프로젝트에서는 `import KNSDK` 대신 브리징 헤더로 헤더를 불러오고,
//  Build Settings 의 Objective-C Bridging Header 와 Defines Module = YES 를 설정합니다.
//

#ifndef TeslaCluster_Bridging_Header_h
#define TeslaCluster_Bridging_Header_h

// 프로젝트의 Objective-C 브리지 (KNSDK 호출을 캡슐화)
#import "Services/KakaoNaviBridge.h"

// 카카오내비 iOS 길찾기 UI SDK (kakaomob/KNSDK-UI, SPM 제품: KNSDK, v1.12.22)
#import <KNSDK/KNSDK.h>       // 인증 및 경로 탐색 SDK
#import <KNSDK/KNNaviView.h>  // 내비게이션 UI SDK
#import <KNSDK/KNSoundPlayer.h>

#endif /* TeslaCluster_Bridging_Header_h */
