import SwiftUI

@main
struct TeslaClusterApp: App {
    @StateObject private var controller = VehicleController()
    @StateObject private var navi = KakaoNaviManager()

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environmentObject(controller)
                .environmentObject(navi)
                .preferredColorScheme(.dark)
                .onAppear {
                    controller.onAppear()
                }
        }
    }
}
