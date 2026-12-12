# 投稿専用 X ブラウザ（XPostOnly）

X のタイムラインを一切表示せず、「投稿」と「通知の閲覧」だけに機能を絞った iOS アプリです。
X の API は使わず、`WKWebView` で `https://x.com/intent/tweet` を表示します。
**複数アカウント**に対応しており、アカウントごとに Cookie を分離して保存します。

## 要件との対応

| 要件 | 実装 |
|---|---|
| ① X API 不使用 | 通信は `WKWebView` のみ。URL 審査もクライアント内で完結 |
| ② 起動時に `intent/tweet` | `PosterWebController.init()` で即ロード。ログイン済みなら X が `/compose/post` へリダイレクトするため両方許可 |
| ③ ログイン維持 | `WKWebsiteDataStore`（Cookie は自動で永続化）。旧バージョンの default ストアのログインも引き継ぎ |
| ④ タイムライン遮断 | 許可リスト方式のナビゲーション審査＋SPA 対策（`pushState`/`replaceState` の JS フック＋`url` の KVO）。`/home` 等を検知したら即キャンセルし「投稿完了」オーバーレイを表示、裏で `intent/tweet` を再ロード |
| ⑤ 再読み込みボタン | 上部バーの 🔄（常に新品の投稿画面に戻る） |
| 通知は見たい | 上部バーの 🔔 で `x.com/notifications` を表示（許可するのはこのページのみ） |
| 複数アカウント | アカウントごとに `WKWebsiteDataStore(forIdentifier:)` を分離。上部バーの 👤 から追加・切替・名前変更・削除 |

## ファイル構成

```
XPostOnly/
├── XPostOnly.xcodeproj/          # Xcode プロジェクト（そのまま開けます）
│   └── xcshareddata/xcschemes/XPostOnly.xcscheme
├── XPostOnly/
│   ├── XPostOnlyApp.swift        # エントリポイント
│   ├── ContentView.swift         # 上部バー・WebView・完了オーバーレイ
│   ├── AccountManager.swift      # アカウント定義・永続化・データストア分離
│   ├── AccountSwitcherView.swift # アカウント切替シート
│   ├── PosterWebController.swift # ナビゲーション審査・Cookie・SPA 対策の本体
│   └── Assets.xcassets           # AppIcon / AccentColor
└── README.md
```

## 開き方・実行

1. `XPostOnly.xcodeproj` を Xcode で開く
2. シミュレータ（iPhone）を選んで ⌘R
3. 実機で動かす場合は Signing & Capabilities で自分の Team を選択し、
   `PRODUCT_BUNDLE_IDENTIFIER`（初期値 `com.example.XPostOnly`）を一意な値に変更
4. 初回だけログイン。以降は起動直後に投稿画面が開きます

最低 iOS 17.0 / Swift 5 モード。依存ライブラリなし。

## 複数アカウントの使い方

1. 上部バーの 👤 をタップ →「アカウントを追加」
2. 新しいアカウントのログイン画面が開くので、X のアカウントでログイン
3. 👤 のバッジ番号で現在のアカウントがわかります。👤 からいつでも切替可能
4. 行を左スワイプ／長押しで「名前を変更」「削除」。削除するとそのアカウントの Cookie も端末から消えます
5. アカウントごとに独立したストアを使うため、複数アカウントのログイン状態が同時に保持されます

> 旧バージョン（単一アカウント）でログイン済みの場合、最初のアカウントは従来の default ストアをそのまま使うため、再ログインは不要です。

## 動作確認チェックリスト

- [ ] 初回起動 → ログイン画面（ログインフローは許可済み）
- [ ] ログイン成功 → 「ログイン完了」オーバーレイ → 投稿画面
- [ ] 投稿 → タイムラインが見えないまま「投稿完了」オーバーレイ → 「新しい投稿」で即再投稿
- [ ] アプリを完全終了 → 再起動 → ログイン不要で即投稿画面（Cookie 永続化）
- [ ] 👤 →「アカウントを追加」→ ログイン画面 → 別アカウントでログイン
- [ ] 👤 でアカウントを切り替えると、それぞれのログイン状態が維持されている
- [ ] アプリを再起動しても、追加したアカウントと選択中のアカウントが維持される
- [ ] アカウントを削除すると、そのアカウントの Cookie が消える
- [ ] 🔄 ボタン → 常に新品の投稿画面
- [ ] 🔔 ボタン → 通知一覧。通知をタップ → ブロックされて投稿画面へ戻る
- [ ] スワイプバック・長押しプレビューでタイムラインが出ない

## 仕様・カスタマイズ

- 許可 URL は `XWebPolicy.evaluate(_:)` に集約。投稿画面のパスが変わったら 1 行追加するだけで対応できます。
- 未ログイン時のログイン導線は `/i/flow/login` と `/i/jf/`（X の新しいログイン/オンボーディングフロー）を許可しています。X 側の仕様変更で別パスに変わった場合は `isLoginPath` に追加してください。
- 通知ページを不要にする場合は、`evaluate` の `/notifications` 許可と `ContentView` の 🔔 ボタンを削除してください。
- アカウントごとのデータは `WKWebsiteDataStore(forIdentifier:)` で分離しています（iOS 17 以降）。最初のアカウントだけは旧バージョンとの互換のため `default` ストアを使用します。
- ログアウト専用ボタンはありません。ログアウトしたい場合は該当アカウントを削除してください（アプリ削除でも全 Cookie が消えます）。
- 投稿画面のカメラ撮影を使う場合のみ、Info.plist に `NSCameraUsageDescription` / `NSMicrophoneUsageDescription` を追加してください（写真ライブラリからの添付は追加設定不要）。
- X は投稿完了後に `/home` へ遷移しますが、これは全てキャンセルされます。もし X が投稿画面に留まる仕様に変わった場合は、オーバーレイは出ず X 自身の「送信しました」トーストが表示されます。
- Google ログインは埋め込み WebView を拒否する場合があります（Safari 風 UA で回避を試みています）。その場合はユーザー名/メールまたは Apple ログインを使用してください。
- 本アプリは個人利用向けです。App Store 配布はガイドライン 4.2（最低限の機能）等でリジェクトされる可能性があります。X の利用規約にも留意してください。
- Swift 6 言語モードで Concurrency エラーが出る場合は、Build Settings の Swift Language Mode を 5 にしてください。

## ライセンス

私的利用のためのサンプル実装です。X の商標・コンテンツの権利は X Corp. に帰属します。