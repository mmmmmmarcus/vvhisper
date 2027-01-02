import UIKit
import BackgroundTasks

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            ProSubscription.shared.start()
        }
        VoiceRefresh.shared.register()
        RetiredModelCleanup.shared.start()
        try? VoiceConfiguration.migrateHostConfiguration()
        MobileConfiguration.sync.start()
        // Recover only diagnostic staging, including files left by a terminated export.
        Task.detached(priority: .utility) { try? KeyboardDimensionStore.shared.recover() }
        return true
    }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        RetiredModelCleanup.shared.handleBackgroundEvents(identifier, completion: completionHandler)
    }
}
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var privacyCover: UIView?
    func sceneWillResignActive(_ scene: UIScene) { setPrivacyCovered(true) }
    func setPrivacyCovered(_ covered: Bool) {
        guard covered else { privacyCover?.removeFromSuperview(); privacyCover = nil; return }
        guard let window, privacyCover == nil else { return }
        let cover = UIView(frame: window.bounds)
        cover.backgroundColor = .systemBackground
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.accessibilityViewIsModal = true
        window.addSubview(cover); privacyCover = cover
    }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let home = MainSettingsViewController()
        let navigation = UINavigationController(rootViewController: home)
        navigation.navigationBar.prefersLargeTitles = true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--keyboard-test") || ProcessInfo.processInfo.arguments.contains("--verify-cursor") || ProcessInfo.processInfo.arguments.contains("--verify-haptics") || ProcessInfo.processInfo.arguments.contains("--verify-dictation") {
            navigation.setViewControllers([home, KeyboardTestViewController()], animated: false)
        }
        #endif
        window.rootViewController = navigation
        window.makeKeyAndVisible(); self.window = window
        activateVoice(from: connectionOptions.urlContexts)
    }
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        activateVoice(from: URLContexts)
    }
    private func activateVoice(from contexts: Set<UIOpenURLContext>) {
        VoiceIPC.remove("activation.json")
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        setPrivacyCovered(false)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Task { await ProSubscription.shared.refresh() }
        }
        RetiredModelCleanup.shared.start()
        MobileConfiguration.sync.refresh()
        // Retry after protected storage becomes available on unlock/foreground.
        Task.detached(priority: .utility) { try? KeyboardDimensionStore.shared.recover() }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--verify-cursor") || ProcessInfo.processInfo.arguments.contains("--verify-haptics") || ProcessInfo.processInfo.arguments.contains("--verify-dictation") { return }
        #endif
        // Setup grants permission and migrates settings, without activating audio.
        guard ServiceSession.baseURL == nil || VoiceConfiguration.cloudConsent else { return }
        VoiceRefresh.shared.schedule()
        VoiceHost.shared.enable()
    }
}

/// The system can delay background refresh. Foreground activation and keyboard
/// appearance also check the current local slot, sharing the Keychain result.
@MainActor final class VoiceRefresh {
    static let shared = VoiceRefresh()
    private let identifier = "com.vvhisper.ios.voice-refresh"
    private var timer: Timer?
    private var registered = false

    func register() {
        guard ServiceSession.baseURL != nil else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { VoiceRefresh.shared.run(task) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(timeChanged),
            name: UIApplication.significantTimeChangeNotification, object: nil)
    }

    @objc private func timeChanged() {
        guard VoiceConfiguration.cloudConsent else { return }
        schedule()
        Task { await ServiceSession.shared.warmUp() }
    }

    func schedule() {
        guard VoiceConfiguration.cloudConsent, ServiceSession.baseURL != nil else { return }
        let next = VoiceRefreshSchedule.window(at: Date()).next
        timer?.invalidate()
        let timer = Timer(fire: next, interval: 0, repeats: false) { _ in
            Task { @MainActor in VoiceRefresh.shared.timeChanged() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        guard registered else { DiagnosticLog.record(.refreshUnavailable); return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = next
        BGTaskScheduler.shared.submitTaskRequest(request) { error in
            DiagnosticLog.record(error == nil ? .refreshScheduled : .refreshUnavailable)
        }
    }

    // An expiration callback can already be queued when the network finishes.
    @MainActor private final class Completion {
        private var task: BGTask?
        init(_ task: BGTask) { self.task = task }
        func finish(_ success: Bool) {
            guard let task else { return }
            self.task = nil
            task.expirationHandler = nil
            task.setTaskCompleted(success: success)
        }
    }

    private func run(_ task: BGTask) {
        guard VoiceConfiguration.cloudConsent else { task.setTaskCompleted(success: true); return }
        schedule()
        DiagnosticLog.record(.refreshStarted)
        let completion = Completion(task)
        let work = Task {
            var success = false
            defer { completion.finish(success && !Task.isCancelled) }
            guard ServiceSession.isEnrolled else { return }
            do {
                try await ServiceSession.shared.prepare()
                try Task.checkCancellation()
                DiagnosticLog.record(.refreshFinished)
                success = true
            } catch { DiagnosticLog.record(.warmupFailed, failure: .classify(error)) }
        }
        task.expirationHandler = {
            Task { @MainActor in
                work.cancel()
                completion.finish(false)
            }
        }
    }
}
