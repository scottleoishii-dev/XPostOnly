import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var manager = AccountManager()
    @State private var showAccounts = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                TopBarView(manager: manager, controller: manager.controller) {
                    showAccounts = true
                }

                WebPanelView(controller: manager.controller)
                    .id(manager.activeAccount.id)
            }

            OverlayHostView(controller: manager.controller)
                .id(manager.activeAccount.id)
                .zIndex(1)
        }
        .sheet(isPresented: $showAccounts) {
            AccountSwitcherView(manager: manager)
        }
    }
}

// MARK: - 上部バー

struct TopBarView: View {
    @ObservedObject var manager: AccountManager
    @ObservedObject var controller: PosterWebController
    let onAccountsTapped: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            Text("投稿専用")
                .font(.headline)

            Spacer()

            // アカウント切り替え
            Button(action: onAccountsTapped) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "person.crop.circle")
                    if manager.accounts.count > 1 {
                        Text("\(manager.activeIndex + 1)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(Circle().fill(Color.accentColor))
                            .offset(x: 7, y: -7)
                    }
                }
            }
            .accessibilityLabel("アカウントを切り替え")

            // 🔔 通知ページ（許可リスト内で唯一の閲覧ページ）
            Button {
                controller.openNotifications()
            } label: {
                Image(systemName: "bell.fill")
                    .foregroundStyle(controller.isOnNotifications ? Color.accentColor : Color.primary)
            }
            .accessibilityLabel("通知")

            // 🔄 再読み込み ＝ 新品の投稿画面に戻る
            Button {
                controller.reloadCompose()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel("再読み込み（新しい投稿画面に戻る）")
        }
        .font(.title3)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

// MARK: - WebView

struct WebPanelView: View {
    @ObservedObject var controller: PosterWebController

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: controller.estimatedProgress)
                .progressViewStyle(.linear)
                .opacity(controller.isLoading ? 1 : 0)
                .frame(height: 2)

            PosterWebView(controller: controller)
        }
    }
}

struct PosterWebView: UIViewRepresentable {
    let controller: PosterWebController

    func makeUIView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - 完了オーバーレイ

struct OverlayHostView: View {
    @ObservedObject var controller: PosterWebController

    var body: some View {
        ZStack {
            if let overlay = controller.overlay {
                CompletionOverlayView(overlay: overlay) {
                    controller.dismissOverlay()
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.overlay)
    }
}

struct CompletionOverlayView: View {
    let overlay: PosterWebController.CompletionOverlay
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: iconName)
                    .font(.system(size: 46))
                    .foregroundStyle(iconColor)

                Text(title)
                    .font(.title2.bold())

                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button(action: onDismiss) {
                    Label(buttonTitle, systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 6)
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(24)
        }
    }

    private var iconName: String {
        switch overlay {
        case .posted:      return "checkmark.circle.fill"
        case .loggedIn:    return "person.crop.circle.badge.checkmark"
        case .blockedPage: return "hand.raised.fill"
        }
    }

    private var iconColor: Color {
        switch overlay {
        case .posted:      return .green
        case .loggedIn:    return .blue
        case .blockedPage: return .orange
        }
    }

    private var title: String {
        switch overlay {
        case .posted:      return "投稿完了"
        case .loggedIn:    return "ログイン完了"
        case .blockedPage: return "このページは表示できません"
        }
    }

    private var subtitle: String {
        switch overlay {
        case .posted:
            return "タイムラインは表示されません。\n投稿画面の準備ができています。"
        case .loggedIn:
            return "ログイン状態は保存されます。\n次回起動からはすぐ投稿画面が開きます。"
        case .blockedPage:
            return "このアプリでは投稿画面と通知のみ表示できます。"
        }
    }

    private var buttonTitle: String {
        overlay == .posted ? "新しい投稿" : "投稿画面へ"
    }
}