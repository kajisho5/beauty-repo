import SwiftUI
import UIKit

struct PrivacySheet: View {
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "Beauty Repo  \(number)  (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("写真と顔の情報") {
                    Text("カメラは、メイクの撮影や商品のバーコード読み取りを選んだときに使います。写真や動画の編集と顔の位置の推定はこの端末内で行います。")
                    Text("顔補正や試着を使った記録には元画像と調整値、顔の範囲、目・鼻・口の位置が含まれます。仕上がりを再現するためだけに使い、個人の識別には使いません。")
                }
                Section("保存と削除") {
                    Text("マイノートはこのアプリ内に保存されます。開発者のサーバーへの送信や広告目的の追跡は行いません。端末のバックアップ設定が適用される場合があります。")
                    Text("ノートを削除するには、対象のノートを開いてマイページの保存設定から保存データを削除してください。検索履歴はカメラの検索履歴画面から個別に削除できます。")
                    Text("手動のバックアップには写真や位置情報、顔の情報が含まれることがあります。暗号化されていないため、他の人が見られない場所に保管してください。共有先や写真アプリに保存したコピーはそちらで削除してください。")
                }
                Section("外部サービスと共有") {
                    Text("Googleで調べる操作をしたときに検索語や商品番号がGoogleに渡ります。商品リンクはブラウザで開きます。ブラウザの履歴は別に管理されます。")
                    Text("AIで文章を整える操作では、対応端末でAppleの端末内モデルに文章を渡します。写真は渡しません。投稿、メーカーへの送信、画像の共有を自動で行うことはありません。")
                    Button("アクセス権を設定で確認") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                Section("ライセンス") {
                    NavigationLink("使用ライブラリと顔検出モデル") {
                        LicenseText(name: "NOTICE")
                    }
                    NavigationLink("Apache License 2.0") {
                        LicenseText(name: "LICENSE")
                    }
                    Text(version).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("プライバシー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

private struct LicenseText: View {
    let name: String
    private var contents: String {
        guard let file = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Web"),
              let text = try? String(contentsOf: file, encoding: .utf8)
        else { return "ライセンスを読み込めませんでした。" }
        return text
    }
    var body: some View {
        ScrollView {
            Text(verbatim: contents).font(.footnote).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("ライセンス")
    }
}
