# Beauty Repo を TestFlight に送る

このフォルダだけで Xcode プロジェクトを開けます。iPhone 用、iOS 17 以降、バージョン 1.0.0、初期ビルド番号 1 です。最新のメイク試着・色比較・カメラ・在庫・レポを同梱し、SwiftUI と WebKit で表示します。初回起動にネット接続やログインは不要です。公開サイトを読み込む仕組みは使っていません。

**手元の Mac は不要です。** [Runway](https://github.com/kajisho5/runway) が GitHub Actions の Mac で Xcode 26 を使ってビルド、署名、TestFlight への送信を行います。ビルド番号は Runway が自動で決めます。iPhone へのインストールには Apple の処理が完了した TestFlight ビルドが必要です。

## 配布先

App Store Connect の「Beauty Repo」と Bundle ID `com.seventhwell.BeautyRepo` は [登録済み](https://github.com/kajisho5/runway/actions/runs/53108256598) です。署名設定は [Runway](https://github.com/kajisho5/runway/blob/main/repos.txt) から GitHub Actions の Secrets に同期します。秘密鍵はソースコードに含めません。

[iOS check](https://github.com/kajisho5/beauty-repo/actions/workflows/ios-check.yml) は署名なしのビルドを確認します。[testflight-check](https://github.com/kajisho5/runway/actions/workflows/testflight-check.yml) では `repo` を `kajisho5/beauty-repo` に設定し、テスター追加のチェックを外して配布状況を確認できます。

## iPhone から TestFlight に送る

1. [testflight](https://github.com/kajisho5/beauty-repo/actions/workflows/testflight.yml) を開き、**Run workflow** → **main** → **Run workflow** を押します。同じ送信は一度だけ実行します。自動化からは `main` 直下の `testflight-request.txt` の作成または更新でも送信を依頼できます。
2. 完了した実行の Summary でバージョンとビルド番号を確認し、[App Store Connect](https://appstoreconnect.apple.com/apps) → Beauty Repo → TestFlight で処理完了を確認します。実行をやり直す前に、同じビルドがすでに届いていないか確認してください。
3. 自分の iPhone で試す場合は、内部テストグループに自分とビルドを追加し、TestFlight で「インストール」を押します。ワークフローではテスターを追加しません。外部テストの審査と App Store の審査にも提出しません。

通常の iOS コード更新ではビルド確認だけが動きます。配布には上記の送信操作が必要です。配布に使う Runway のバージョンは `.github/workflows/testflight.yml` の `uses` で固定しています。更新時は参照先の署名処理と入力項目を確認してください。

## 外部テスト

[App Store Connect の TestFlight](https://appstoreconnect.apple.com/apps/6855028204/testflight/ios) で、対象バージョンとビルド番号、審査状態を確認できます。外部グループ名は「Beauty Repo Beta」です。参加リンクはグループ画面からコピーしてください。初回の外部テストには Apple のベータ審査が必要です。

[testflight-external](https://github.com/kajisho5/beauty-repo/actions/workflows/testflight-external.yml) は `main` から手動で実行します。配布対象のバージョンとビルド番号を指定してください。

- `status` は現在のビルド、グループ、参加リンクの状態だけを確認します。
- `prepare` は内部グループと外部グループを用意し、ビルドを割り当て、日本語の説明とテスト項目、Apple が確認する審査情報を設定します。招待メールの送信やベータ審査への提出は行いません。
- `submit` は設定を確認してから、未提出のビルドを **TestFlight のベータ審査にだけ** 提出します。審査中や承認済みのビルドは再提出しません。

テスターに表示するフィードバック先は、App Store Connect の既存値を優先し、未設定ならリポジトリの Secret `BETA_FEEDBACK_EMAIL` を使います。両方とも空の場合に限り、オプションを明示的にオンにすると Runway の審査用メールをテスターにも表示します。その他の審査用連絡先は Apple の審査情報にだけ登録します。公開ログには参加リンクの平文や連絡先を出しません。

## Mac の Xcode から手動で送る場合（任意）

1. ZIP を展開し、`BeautyRepo.xcodeproj` を Xcode で開きます。Node.js や CocoaPods は不要です。
2. Xcode の Settings → Accounts で配布に使う Apple Account にサインインします。プロジェクトの TARGETS → BeautyRepo → Signing & Capabilities で Automatically manage signing をオンにし、配布する Team を選びます。
3. Bundle Identifier は登録済みの `com.seventhwell.BeautyRepo` を使います。App Store Connect のアプリ記録は上記と共通です。

### Xcode で確認して送信

1. 接続した iPhone を選んで ▶︎ Run を押し、下の動作確認を行います。初回は空のマイノートです。初期状態で自動保存を有効にしています。プロフィールからサンプル入りノートに切り替えられます。
2. Xcode の実行先を Any iOS Device (arm64) に変更します。Product → Archive を選びます。共有スキームの Archive は Release に設定済みです。
3. Window → Organizer → Archives で該当のアーカイブを選びます。Validate App で確認し、Distribute App → App Store Connect → Upload の順に進みます。Xcode の版によっては App Store Connect の選択後にそのまま送信画面に進みます。
4. App Store Connect → Beauty Repo → TestFlight に処理済みのビルドが表示されたら、まず内部テストグループに追加します。アップロードだけではテスターに配布されません。
5. 外部テストではテスト情報と審査用連絡先を入力し、必要に応じてベータ版審査に提出します。テスト内容の文例は [TestFlight-ja.md](TestFlight-ja.md) にあります。送信済みのバージョンを再送する場合は Build を増やします。

## 実機での確認項目

- 起動直後にカメラの許可を求めないこと。「今日」→「撮影」→「カメラを使う」で許可し、前後切替、シャッター、バーコード読み取り、アプリを閉じたときのカメラ停止を確認します。アクセス拒否時は写真選択と手入力を確認します。メイク撮影ではマイクを要求せず、アプリ内で効果音を鳴らしません。端末やシステムのカメラが出す音は保証できません。
- 「今日」→「メイクを試す」で正面から撮った自撮りを選び、フルメイク、アイシャドウ、チーク、薄づき、4枚比較、PNG の保存と共有を確認します。顔の位置や色は推定値です。
- 記録を保存してアプリを終了し、再度開いて写真と使用品を確認します。「マイページ」からバックアップを「ファイル」に保存し、テスト用ノートで復元を確認します。復元先の記録が置き換わります。公開 Web 版とは自動同期しません。
- 「動画を編集」で短い動画の書き出しを確認します。WebKit の対応状況によって動画作成が使えない場合があります。最大30秒、音声なしです。
- 「レポ」で手動下書きと、Apple Intelligence が有効な日本語対応端末での文章調整を確認します。AI の利用には iOS 26 以降と対応端末が必要です。非対応の場合は入力済みの文章が残ります。
- 機内モードで再起動、顔補正、ノートの読み書きを確認します。Google 検索と商品ページの閲覧にはネット接続が必要です。アプリの削除前にバックアップを取ってください。

## ターミナルで実行する場合

Xcode の画面から送る場合、この節の操作は不要です。Mac のターミナルでこの README が入っているフォルダに移動し、Python 3 と Xcode コマンドラインツールを利用します。

```bash
# 設定と同梱ファイルを確認
python3 scripts/preflight.py
# 署名せずシミュレータ向けにビルド
bash scripts/testflight.sh
```

`TEAM_ID` は Developer の Membership にある10文字のチーム ID です。次の例の値を自分の登録に合わせます。

```bash
export TEAM_ID="自分のチームID"
export BUNDLE_ID="com.seventhwell.BeautyRepo"
export BUILD_NUMBER="1"
# アーカイブの作成と署名検証だけを行う
bash scripts/testflight.sh archive
```

送信まで一度に行うときは、上の環境変数を設定して次を実行します。新しくアーカイブを作成して Apple に送信します。手元にあるアーカイブを送る場合は Organizer を使用します。

```bash
bash scripts/testflight.sh upload
```

自動署名では Xcode に登録したアカウントを使用します。チームの App Store Connect API キーを使う場合に限り、保管済みの .p8 への絶対パスを `ASC_KEY_PATH` に、キー ID と Issuer ID を `ASC_KEY_ID`、`ASC_ISSUER_ID` に設定します。秘密鍵はこのフォルダやリポジトリの外に保管します。

## プライバシーと配布時の確認

- 「プロフィール」→「プライバシーとライセンス」に、顔の範囲や目鼻口の位置を含む処理、保存、削除、外部サービスについて記載しています。バックアップには写真や顔の情報が含まれ、ファイル自体は暗号化されていません。
- 広告・トラッキング用の SDK や開発者宛てのアップロード機能は入れていません。手動の Google 検索、外部リンク、共有先は別サービスです。アプリ内の WebKit データはアプリごとの保存領域に入ります。OS のバックアップやストレージ管理の影響を受ける場合があります。
- PrivacyInfo.xcprivacy と Info.plist の暗号化申告は現状の構成に合わせた初期設定です。App Store Connect の申告、利用する SDK、開発者の実際のデータ取扱いと一致するか、送信前にチームで確認します。ストア公開に必要なポリシー URL・サポート連絡先は運営者のものを使います。
