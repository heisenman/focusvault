import SwiftUI
import SwiftData
import UserNotifications

@main
struct FocusVaultApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var boot = Boot()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            switch boot.state {
            case .ready(let env):
                RootView()
                    .environment(env)
                    .environment(env.settings)
                    .environment(env.router)
                    .modelContainer(env.container)
                    .preferredColorScheme(env.settings.settings.appearance.colorScheme)
                    .task {
                        NotificationRouter.shared.environment = env
                        await env.onLaunch()
                    }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active { Task { await env.onForeground() } }
                    }
            case .failed(let message):
                StartupErrorView(message: message) { boot.start() }
            }
        }
    }
}

@MainActor
@Observable
final class Boot {
    enum State {
        case ready(AppEnvironment)
        case failed(String)
    }

    var state: State

    init() {
        state = Boot.makeState()
    }

    func start() { state = Boot.makeState() }

    private static func makeState() -> State {
        do { return .ready(try AppEnvironment.live()) }
        catch { return .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
    }
}

/// Shown only if the database can't be opened. Never deletes data automatically.
struct StartupErrorView: View {
    var message: String
    var retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("FocusVault Couldn't Start", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(message + "\n\nIf your iPhone is low on storage, free some space and try again.")
        } actions: {
            Button("Try Again", action: retry).buttonStyle(.borderedProminent)
        }
        .screenBackground()
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let idString = response.notification.request.content.userInfo["taskID"] as? String
        let action = response.actionIdentifier
        guard let idString, let id = UUID(uuidString: idString) else { return }
        await MainActor.run { NotificationRouter.shared.handle(taskID: id, action: action) }
    }
}

/// Routes notification taps/actions into the running app.
@MainActor
final class NotificationRouter {
    static let shared = NotificationRouter()
    /// A notification tapped while the app was launching is handled once the environment is ready.
    weak var environment: AppEnvironment? {
        didSet {
            if environment != nil, let (id, action) = pending {
                pending = nil
                handle(taskID: id, action: action)
            }
        }
    }
    private var pending: (UUID, String)?

    func handle(taskID: UUID, action: String) {
        guard let env = environment else { pending = (taskID, action); return }
        guard let task = env.tasks.task(id: taskID) else { return }
        if action == ReminderService.completeActionID {
            env.tasks.complete(task)
        } else {
            env.router.presentedTask = task
        }
    }
}
