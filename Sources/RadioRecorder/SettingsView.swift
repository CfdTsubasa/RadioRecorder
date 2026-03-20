import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var store: RadioStore
    @State private var ffmpegStatus: FFmpegStatus = .unknown
    @State private var mail: String = UserDefaults.standard.string(forKey: "radikoMail") ?? ""
    @State private var password: String = KeychainHelper.load(key: "radikoPassword") ?? ""

    enum FFmpegStatus {
        case unknown, found(String), notFound
    }

    var body: some View {
        Form {
            Section("録音") {
                HStack {
                    Text("保存フォルダ")
                    Spacer()
                    Text(store.recordingFolder)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: 300, alignment: .trailing)
                    Button("変更...") {
                        chooseFolder()
                    }
                }

                Button("フォルダを開く") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: store.recordingFolder))
                }
                .buttonStyle(.borderless)
            }

            Section("ffmpeg") {
                HStack {
                    Text("ffmpeg パス")
                    Spacer()
                    switch ffmpegStatus {
                    case .unknown:
                        Text("確認中...")
                            .foregroundStyle(.secondary)
                    case .found(let path):
                        Label(path, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    case .notFound:
                        Label("見つかりません", systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                }

                if case .notFound = ffmpegStatus {
                    Text("`brew install ffmpeg` を実行してインストールしてください")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("タイムフリー高速ダウンロード") {
                Picker("並列ダウンロード数", selection: $store.downloadConcurrency) {
                    ForEach([1, 8, 16, 20, 30, 40, 50], id: \.self) { n in
                        Text(n == 1 ? "1（等倍速）" : "\(n)分割").tag(n)
                    }
                }
                Text("過去番組の時間範囲を分割して並列ダウンロードします。ライブ録音には影響しません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("radiko アカウント") {
                TextField("メールアドレス", text: $mail)
                    .textContentType(.emailAddress)

                SecureField("パスワード", text: $password)
                    .textContentType(.password)

                HStack {
                    switch store.loginStatus {
                    case .loggedOut:
                        Button("ログイン") { store.login(mail: mail, password: password) }
                            .disabled(mail.isEmpty || password.isEmpty)
                    case .loading:
                        ProgressView().scaleEffect(0.7)
                        Text("ログイン中...").foregroundStyle(.secondary).font(.caption)
                    case .loggedIn(let m):
                        VStack(alignment: .leading, spacing: 2) {
                            Label(m, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.caption)
                            HStack(spacing: 6) {
                                planBadge("タイムフリー30", active: store.hasTimefree30)
                                planBadge("エリアフリー",   active: store.hasAreafree)
                            }
                        }
                        Spacer()
                        Button("ログアウト") { store.logout() }
                            .foregroundStyle(.red)
                    case .failed(let msg):
                        Label(msg, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red).font(.caption).lineLimit(2)
                        Spacer()
                        Button("再試行") { store.login(mail: mail, password: password) }
                    }
                }

                Text("タイムフリー30プラン・ダブルプランをご利用の場合はログインしてください。過去30日分の番組が録音できます。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("認証トークン") {
                Button("再認証") {
                    Task { try? await RadikoClient.shared.authenticate() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("設定")
        .onAppear { checkFFmpeg() }
    }

    @ViewBuilder
    private func planBadge(_ label: String, active: Bool) -> some View {
        Text(label)
            .font(.caption2).fontWeight(.medium)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1))
            .foregroundStyle(active ? Color.accentColor : .secondary)
            .cornerRadius(4)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "録音ファイルの保存先フォルダを選択してください"
        panel.prompt = "選択"
        panel.begin { response in
            if response == .OK, let url = panel.url {
                store.recordingFolder = url.path
            }
        }
    }

    private func checkFFmpeg() {
        Task.detached {
            let candidates = ["/usr/local/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg", "/usr/bin/ffmpeg"]
            for path in candidates {
                if FileManager.default.fileExists(atPath: path) {
                    await MainActor.run { self.ffmpegStatus = .found(path) }
                    return
                }
            }
            // Try `which ffmpeg`
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/which")
            p.arguments = ["ffmpeg"]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            await MainActor.run {
                if !output.isEmpty {
                    self.ffmpegStatus = .found(output)
                } else {
                    self.ffmpegStatus = .notFound
                }
            }
        }
    }
}
