import SwiftUI

/// 收藏中心：两个维度管理收藏。
/// - 本地收藏：App 自己的书架（Aidoku 式 Library），详情页 ♥ 收藏，跨源聚合，不依赖源站登录
/// - 站点收藏：各网站账号上的收藏（与源站网页同一份），按源分类查看
struct FavoritesHubView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared
    @ObservedObject private var favs = LocalFavorites.shared

    @State private var segment = 0   // 0 本地 / 1 站点

    /// 站点收藏段：支持收藏的源（已登录的排前面），其余按源顺序
    private var favRows: [SourceRow] {
        hub.rows.filter { $0.canFavorites }
            .sorted { a, b in
                if a.logged != b.logged { return a.logged }
                return hub.rows.firstIndex(of: a) ?? 0 < hub.rows.firstIndex(of: b) ?? 0
            }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "收藏",
                subtitle: segment == 0
                    ? (favs.items.isEmpty ? nil : "\(favs.items.count) 本")
                    : (favRows.isEmpty ? nil : "\(favRows.filter { $0.logged }.count)/\(favRows.count) 个源已登录"),
                onBack: { dismiss() }
            )
            HLine()

            // 分段：本地收藏 / 站点收藏（两套收藏体系并列）
            HStack(spacing: 8) {
                segButton("本地收藏", index: 0)
                segButton("站点收藏", index: 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            if segment == 0 {
                localSection
            } else {
                siteSection
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await hub.load() }
    }

    // ────────────────────────── 本地收藏 ──────────────────────────

    private var localSection: some View {
        ScrollView {
            if favs.items.isEmpty {
                VStack(spacing: 10) {
                    EmptyHint(
                        title: "本地收藏是空的",
                        message: "在看任意漫画的详情页点 ♥ 收进这里，不用登录源站也能收藏。",
                        glyph: .heart
                    )
                }
                .padding(.bottom, 40)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(favs.items) { item in
                        NavigationLink {
                            DetailView(work: favs.work(of: item))
                        } label: {
                            ComicCell(title: item.title, cover: item.cover, sub: item.sourceName, seed: item.id.hashValue)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                favs.remove(item.sourceKey, item.comicId)
                            } label: {
                                Label("取消收藏", systemImage: "heart.slash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 12)

                Text("长按封面可取消收藏；详情页里再点一次 ♥ 也可以。")
                    .font(.system(size: 10.5))
                    .foregroundColor(c.fg3)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
            }
        }
    }

    // ────────────────────────── 站点收藏 ──────────────────────────

    private var siteSection: some View {
        ScrollView {
            if favRows.isEmpty {
                VStack(spacing: 10) {
                    EmptyHint(
                        title: "没有支持收藏的源",
                        message: "nhentai / E-Hentai / 绅士漫画这类要登录的源才带站点收藏。",
                        glyph: .heartPlus
                    )
                }
                .padding(.bottom, 40)
            } else {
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
                .padding(.top, 4)

                NoteBar(
                    text: "看的是各网站账号里的收藏，与源站双向联动：详情页点 ♥+ 收藏，源站网页立刻可见；网页上收藏的，点开对应源也能看到。未登录的源点进去会先看到登录提示。",
                    tone: .neutral,
                    inset: false
                )
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 30)
            }
        }
    }

    // ────────────────────────── 公共小件 ──────────────────────────

    private func segButton(_ title: String, index: Int) -> some View {
        Button {
            segment = index
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: segment == index ? .semibold : .regular))
                .foregroundColor(segment == index ? c.accentInk : c.fg2)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(segment == index ? c.accent : c.chip)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func favRow(_ row: SourceRow, _ idx: Int) -> some View {
        HStack(spacing: 13) {
            GlyphView(glyph: .heartPlus, tint: .white, size: 16, strokeWidth: 1.7)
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
