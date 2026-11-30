import SwiftUI

/// 收藏管理：按源分类的站点收藏入口。
///
/// 只列「源声明了 favorites」的站（引擎 sources() 的 canFavorites），
/// 已登录的排前面。点进某个源看该站收藏列表（FavoritesView，站点账号上的真实收藏）。
/// 收藏 / 取消收藏在详情页 ♥ 按钮做，这里只管「看」。
struct FavoritesHubView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared

    /// 已登录的排前面，其余按源顺序
    private var favRows: [SourceRow] {
        hub.rows.filter { $0.canFavorites }
            .sorted { a, b in
                if a.logged != b.logged { return a.logged }
                return hub.rows.firstIndex(of: a) ?? 0 < hub.rows.firstIndex(of: b) ?? 0
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "收藏",
                subtitle: favRows.isEmpty ? nil : "\(favRows.filter { $0.logged }.count)/\(favRows.count) 个源已登录",
                onBack: { dismiss() }
            )
            HLine()

            if favRows.isEmpty {
                VStack(spacing: 10) {
                    EmptyHint(
                        title: "没有支持收藏的源",
                        message: "nhentai / E-Hentai / 绅士漫画这类要登录的源才带站点收藏。",
                        glyph: .heart
                    )
                }
                .padding(.bottom, 40)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(favRows.enumerated()), id: \.element.id) { idx, row in
                            NavigationLink {
                                FavoritesView(key: row.key, fallbackName: row.name)
                            } label: {
                                favRow(row, idx)
                            }
                            .buttonStyle(.plain)
                            if idx < favRows.count - 1 {
                                HLine().padding(.leading, 62)
                            }
                        }
                    }
                    .background(c.card2)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(c.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    NoteBar(
                        text: "看的是各网站账号里的收藏，与源站双向联动：在漫画详情页点 ♥ 收藏，源站网页立刻可见；网页上收藏的，点开对应源也能看到。未登录的源点进去会先看到登录提示。",
                        tone: .neutral,
                        inset: false
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await hub.load() }
    }

    private func favRow(_ row: SourceRow, _ idx: Int) -> some View {
        HStack(spacing: 13) {
            GlyphView(glyph: .heart, tint: .white, size: 16, strokeWidth: 1.7)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(
                            colors: PosterPalette.bySeed(idx + 3),
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                )
            VStack(alignment: .leading, spacing: 2.5) {
                Text(row.name)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundColor(c.fg)
                HStack(spacing: 5) {
                    if row.logged {
                        Circle().fill(c.ok).frame(width: 5.5, height: 5.5)
                    }
                    Text(row.logged ? "已登录 · 点开看站点收藏" : "未登录 · 进去先登录")
                        .font(.system(size: 11))
                        .foregroundColor(row.logged ? c.ok : c.fg3)
                }
            }
            Spacer(minLength: 0)
            GlyphView(glyph: .right, tint: c.fg3, size: 14, strokeWidth: 1.6)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}
