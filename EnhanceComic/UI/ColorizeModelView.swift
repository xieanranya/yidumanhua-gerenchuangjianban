import SwiftUI

/// AI 上色模型管理（「我的」页入口）：模型的常驻下载管理——
/// 下载一次永久生效；卸载 App 会清除（覆盖安装保留），删了随时可以在这里重新下。
struct ColorizeModelView: View {

    @ObservedObject private var colorizeStore = ColorizeModelStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SubHeader(
                    title: "AI 上色模型",
                    subtitle: "下载一次，永久使用",
                    onBack: { dismiss() },
                    trailing: nil
                )
                HLine()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("动漫模型 · 约 117MB")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(c.fg)
                        Spacer(minLength: 0)
                        switch colorizeStore.state {
                        case .ready:
                            Text("已下载")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(c.ok)
                        case .downloading:
                            Text("\(Int(colorizeStore.progress * 100))%")
                                .font(.system(size: 11))
                                .foregroundColor(c.accent)
                        default:
                            EmptyView()
                        }
                    }

                    Text("manga-colorizer-fp32 · 明快平涂（黑白漫画自动上色）")
                        .font(.system(size: 10.5))
                        .foregroundColor(c.fg3)

                    Spacer(minLength: 4)

                    switch colorizeStore.state {
                    case .downloading:
                        ProgressView(value: colorizeStore.progress)
                            .tint(c.accent)
                        Text("下载中（断点续传，完成后自动生效）…")
                            .font(.system(size: 10.5))
                            .foregroundColor(c.fg3)
                            .padding(.top, 5)
                    case .ready:
                        Button {
                            ColorizeEngine.deleteModel()
                            colorizeStore.refresh()
                        } label: {
                            Text("删除模型")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(c.bad)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(c.card)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(c.border, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        Text("删除后看黑白漫画会要求重新下载，可随时在这里再下。")
                            .font(.system(size: 10))
                            .foregroundColor(c.fg3)
                            .padding(.top, 6)
                    case .failed(let msg):
                        Text("下载失败：\(msg)")
                            .font(.system(size: 10.5))
                            .foregroundColor(c.bad)
                        Button {
                            colorizeStore.startDownload()
                        } label: {
                            Text("重试下载（117MB，仅一次）")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(c.accent))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                    default:
                        Button {
                            colorizeStore.startDownload()
                        } label: {
                            Text("下载模型（117MB，仅一次）")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(c.accent))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.card2)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(c.border, lineWidth: 0.5)
                )
                .padding(.horizontal, 18)
                .padding(.top, 10)

                Text("模型保存在应用数据目录里，「覆盖安装」升级不影响；"
                    + "但卸载 App 会清除，重装后在这里重新下载即可。"
                    + "写实（DDColor）风格模型目前仅在安卓端提供。")
                    .font(.system(size: 10.5))
                    .foregroundColor(c.fg3)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { colorizeStore.refresh() }
    }
}
