import PagdandiApp
import SwiftUI
import UIKit

@main struct PagdandiMain: App {
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene { WindowGroup { PagdandiView() } }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ a: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler: @escaping () -> Void) { PagdandiView.wake(completionHandler) }
}
