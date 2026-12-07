import SwiftUI

@main
struct EnhanceComicApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = LibraryStore()
    @StateObject private var ui = UiStore()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environmentObject(store)
                .environmentObject(ui)
                .onAppear {
                    DownloadManager.shared.attach(store)
                    // 上色崩溃熔断：上次 App 死在上色推理中（native 崩溃无法捕获）→ 自动关掉上色开关
                    ColorizeEngine.checkAndAutoDisable(store)
                }
        }
    }
}
