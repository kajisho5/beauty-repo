import SwiftUI
import UserNotifications

// Explicitly enabled on the personal notebook only. The visible notification omits
// campaign names, product names, photos and the contents of private drafts.
enum DueNotifications {
    static let prefix = "beauty.report."
    static func refresh(_ reports: [BeautyReport], enabled: Bool) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests()
            .map(\.identifier).filter { $0.hasPrefix(prefix) }
        guard !Task.isCancelled else { return }
        if !old.isEmpty { center.removePendingNotificationRequests(withIdentifiers:old) }
        guard enabled else { return }
        let tasks = reports.filter { !$0.done && ($0.deadline ?? .distantPast) > Date() }
            .sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
        for task in tasks.prefix(50) {
            guard !Task.isCancelled, let end = task.deadline else { return }
            let reminder = end.addingTimeInterval(-86400)
            let alertTime = reminder > Date() ? reminder : end.addingTimeInterval(-3600)
            guard alertTime > Date() else { continue }
            let message = UNMutableNotificationContent()
            message.title = "レポの締切が近づいています"
            message.body = "「レポ」で下書きと投稿期限を確認しましょう。"
            message.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents(
                [.year,.month,.day,.hour,.minute], from:alertTime),repeats:false)
            let request = UNNotificationRequest(identifier:prefix + task.id.uuidString,content:message,trigger:trigger)
            try? await center.add(request)
        }
    }
}

struct DeadlineToggle: View {
    @AppStorage("beauty.notify") private var enabled = false
    @State private var denied = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Toggle(isOn:Binding(get:{ enabled },set:{ newValue in
                guard newValue else { enabled = false; return }
                Task { @MainActor in
                    do {
                        enabled = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
                        denied = !enabled
                    } catch { denied = true }
                }
            })) { Label("レポの締切を通知",systemImage:"bell.badge") }
            .alert("通知が許可されていません",isPresented:$denied) {
                Button("設定を開く") {
                    if let url = URL(string:UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("閉じる",role:.cancel) {}
            }
        } footer: { Text("マイノートの下書きが対象です。締切の24時間前、直前に登録した場合は1時間前に通知します。残り1時間以内の場合は通知しません。") }
    }
}
