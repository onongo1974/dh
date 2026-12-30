import SwiftUI

@main
struct TeslaClusterApp: App {
    @StateObject private var controller = VehicleController()

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
                .onAppear {
                    controller.onAppear()
                }
        }
    }
}
