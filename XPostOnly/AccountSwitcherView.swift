import SwiftUI

struct AccountSwitcherView: View {
    @ObservedObject var manager: AccountManager
    @Environment(\.dismiss) private var dismiss

    @State private var renamingAccount: Account?
    @State private var renameText = ""
    @State private var deletingAccount: Account?

    var body: some View {
        NavigationStack {
            List {
                Section("アカウント") {
                    ForEach(manager.accounts) { account in
                        accountRow(account)
                    }
                }

                Section {
                    Button {
                        manager.addAccount()
                        dismiss()
                    } label: {
                        Label("アカウントを追加", systemImage: "person.badge.plus")
                    }
                } footer: {
                    Text("アカウントごとに Cookie を分離して保存します。追加後、X のログイン画面から別のアカウントでログインしてください。")
                }
            }
            .navigationTitle("アカウント")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .alert("アカウント名を変更", isPresented: renameAlertPresented) {
                TextField("名前", text: $renameText)
                Button("保存") {
                    if let account = renamingAccount {
                        manager.rename(account, to: renameText)
                    }
                    renamingAccount = nil
                }
                Button("キャンセル", role: .cancel) {
                    renamingAccount = nil
                }
            } message: {
                Text("この端末内だけで使う表示名です。")
            }
            .confirmationDialog("アカウントを削除",
                                isPresented: deleteDialogPresented,
                                titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    if let account = deletingAccount {
                        manager.delete(account)
                    }
                    deletingAccount = nil
                }
                Button("キャンセル", role: .cancel) {
                    deletingAccount = nil
                }
            } message: {
                Text("「\(deletingAccount?.name ?? "")」のログイン情報（Cookie）をこの端末から削除します。")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var renameAlertPresented: Binding<Bool> {
        Binding(
            get: { renamingAccount != nil },
            set: { if !$0 { renamingAccount = nil } }
        )
    }

    private var deleteDialogPresented: Binding<Bool> {
        Binding(
            get: { deletingAccount != nil },
            set: { if !$0 { deletingAccount = nil } }
        )
    }

    private func accountRow(_ account: Account) -> some View {
        Button {
            manager.select(account)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                    Text(String(account.name.prefix(1)))
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .foregroundStyle(.primary)
                    if account.id == manager.activeAccount.id {
                        Text("使用中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if account.id == manager.activeAccount.id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deletingAccount = account
            } label: {
                Label("削除", systemImage: "trash")
            }

            Button {
                beginRename(account)
            } label: {
                Label("名前", systemImage: "pencil")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button {
                beginRename(account)
            } label: {
                Label("名前を変更", systemImage: "pencil")
            }

            Button(role: .destructive) {
                deletingAccount = account
            } label: {
                Label("削除", systemImage: "trash")
            }
        }
    }

    private func beginRename(_ account: Account) {
        renameText = account.name
        renamingAccount = account
    }
}