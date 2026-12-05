import Foundation
import CoreGraphics

/// 阅读器和页面管线之间的门面。
///
/// `ReaderView` 原来直接调用 `BookSession.render / cachedRender / isRendered`；
/// 现在统一转到 `PagePipeline` + `PageSource`。渲染行为不变：解码、裁白边、
/// 增强、缓存的逻辑与旧路径一致，只是把「页面从哪来」隔离出来，
/// 以后在线章节 / 下载章节可以复用同一套阅读器。
final class ReaderPageEngine: @unchecked Sendable {

    let source: PageSource
    private let pipeline: PagePipeline

    init(session: BookSession) {
        self.source = LocalBookSource(session: session)
        self.pipeline = PagePipeline()
    }

    /// 取一页成品图（解码 + 增强 + 裁切），命中缓存时直接返回。
    func render(
        at index: Int,
        maxWidth: CGFloat,
        settings: EnhanceSettings,
        crop: Bool,
        half: Int,
        rightToLeft: Bool
    ) -> CGImage? {
        pipeline.render(
            source: source,
            index: index,
            maxWidth: maxWidth,
            settings: settings,
            crop: crop,
            half: half,
            rightToLeft: rightToLeft
        )
    }

    /// 同步缓存探测，供滚动中重建的单元格在同一帧显示。
    func cachedRender(
        at index: Int,
        maxWidth: CGFloat,
        settings: EnhanceSettings,
        crop: Bool,
        half: Int,
        rightToLeft: Bool
    ) -> CGImage? {
        pipeline.cached(
            source: source,
            index: index,
            maxWidth: maxWidth,
            settings: settings,
            crop: crop,
            half: half,
            rightToLeft: rightToLeft
        )
    }

    /// 预取前先问一句：已经渲染过的页不要再进后台队列。
    func isRendered(
        at index: Int,
        maxWidth: CGFloat,
        settings: EnhanceSettings,
        crop: Bool,
        half: Int,
        rightToLeft: Bool
    ) -> Bool {
        pipeline.cached(
            source: source,
            index: index,
            maxWidth: maxWidth,
            settings: settings,
            crop: crop,
            half: half,
            rightToLeft: rightToLeft
        ) != nil
    }
}
