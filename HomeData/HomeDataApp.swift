import SwiftUI

@main
struct HomeDataApp: App {
    @State private var agent = Agent()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(agent)
        }
    }
}
