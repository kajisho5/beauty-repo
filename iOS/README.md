# Beauty Repo · iPhone版

iOS 17 以降の iPhone で使える、写真とコスメのノートです。ビルド2から画面は SwiftUI、撮影は AVFoundation、顔の検出とバーコードは Vision、画像処理は Core Image と Core Graphics です。アプリ起動時にウェブサイトや外部モデルを読み込みません。

## ビルド1からの移行

**ビルド1を削除する前に、マイページの「バックアップ」から「ファイル」に保存してください。** 旧版で記録がある場合、Swift版は以前の保存領域を自動で読み取りません。更新してしまった場合は、TestFlight の「以前のビルド」からビルド1を再インストールできる場合があります。アプリを削除すると端末内のデータが消えるため、先に書き出すことを推奨します。

1. 旧版で拡張子が `.beautyrepo` のファイルを書き出します。
2. Swift版の「今日」右上のアイコン →「マイページ」→「バックアップを読み込む」を開きます。自分の記録はマイノートを選んだ状態で読み込みます。
3. 「現在のノートに追加」を選び、商品・記録・レポと写真を確認してください。旧版のデータは毎回新しいIDで取り込むので、同じ旧ファイルの再読み込みは重複します。

旧版の加工パラメータや顔の位置情報は再現しません。色のラベルはメモ、コラージュ素材は個別の写真として引き継ぎます。仕上がりを残すには更新前に写真アプリにも保存してください。新旧どちらのバックアップにも検索履歴は含まれません。バックアップファイルは暗号化されないため保管先にご注意ください。

## 試し方

- 「今日」右上のマイページでサンプル入りノートを開けます。自分のノートとは別の場所に保存されます。
- 「撮影」でタイマー、グリッド、倍率、前後切り替え、ライブフィルターと美肌の強さを確認します。動画フレームから静止画を生成し、アプリ独自のシャッター音は再生しません。解像度は映像入力に依存し、端末や地域による音の違いがあります。
- 「写真編集」で顔の写真を選び「メイク」から各パーツを調整します。検出できない場合は手動で位置を合わせます。編集画面右上のメニューで、2〜9枚の一括編集と仕上げコードの共有・読み込みができます。コードには写真や顔の位置情報は含みません。
- 「色を比べる」では腕に塗った色を最大12か所タップし、品番や色名を付けます。読み取り値は照明によって変わります。
- 「＋」からコラージュと動画編集を開けます。動画は最長30秒、音声を除いて書き出します。
- 「持ちもの」でウィッシュリスト、在庫、開封日を管理します。「商品検索」でバーコードを読み、内容を確認してからGoogleで調べます。
- 「レポ」から商品の提供表記と期限を確認します。マイページで通知をオンにすると、未完了のレポの締切前に端末内で通知します。文章調整には対応デバイスと日本語の Apple Intelligence が有効な iOS 26 以降が必要です。手動でも書けます。

## ビルド

Xcode 26 以降で `BeautyRepo.xcodeproj` を開き、共有スキーム `BeautyRepo` を選びます。外部ライブラリ、Node.js、CocoaPods は不要です。ソースファイルの追加や削除時はリポジトリのルートで `python3 iOS/scripts/project.py` を実行してプロジェクトを再生成します。

```sh
python3 iOS/scripts/preflight.py
python3 iOS/scripts/test_testflight.py -v
bash iOS/scripts/testflight.sh
bash iOS/scripts/simulator.sh
```

最後の2つは Mac の Xcode、または [iOS check](https://github.com/kajisho5/beauty-repo/actions/workflows/ios-check.yml) で実行します。診断はシミュレータのデバッグビルドだけで動きます。カメラ、バーコードの実物、Apple Intelligence、動画の書き出しとストレージの権限は実機でも確認してください。

## 配布

[Runway](https://github.com/kajisho5/runway) の署名設定を使います。Apple の秘密鍵や個人情報をソースやログに出さないでください。

- [testflight](https://github.com/kajisho5/beauty-repo/actions/workflows/testflight.yml) を main で実行すると、ビルド番号を上げて署名し、Appleへ送信します。内部グループの既存テスターは自動配信の対象です。
- [testflight-owner](https://github.com/kajisho5/beauty-repo/actions/workflows/testflight-owner.yml) でアカウント所有者の参加状態を確認できます。
- [testflight-external](https://github.com/kajisho5/beauty-repo/actions/workflows/testflight-external.yml) は実行時に対象のバージョンとビルド番号を指定します。status は照会、prepare はグループの設定とビルドの割り当て、submit は必要な場合にベータ審査に提出します。App Storeの公開審査は別です。
- [App Store Connect](https://appstoreconnect.apple.com/apps/6855028204/testflight/ios) で審査状況と外部テスター向けリンクを確認できます。
