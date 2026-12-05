import Foundation
import CoreGraphics

/// 解码 → 增强 → 裁切 → 缓存 的唯一入口。
///
/// 行为和 `BookSession.render` 一致，但只依赖 `PageSource` 协议：
/// 以后接在线章节时，同一套缓存和滤镜可以直接复用，不必再复制一份。
///
/// 目前 `ReaderView` 仍走 BookSession 的旧路径；等新路径在真机上逐项对照过
/// 翻页、裁边、双页之后再切换，旧路径保留作为回退。
final class PagePipeline {

    private let cache = NSCache<NSString, CGImage>()

    init(countLimit: Int = 24, costLimit: Int = 120 * 1024 * 1024) {
        cache.countLimit = countLimit
        cache.totalCostLimit = costLimit
    }

    /// 取一页成品图；同样参数第二次调用直接命中缓存。
    func render(
        source: PageSource,
        index: Int,
        maxWidth: CGFloat,
        settings: EnhanceSettings,
        crop: Bool,
        half: Int = 0,
        rightToLeft: Bool = true
    ) -> CGImage? {
        let key = cacheKey(
            source: source,
            index: index,
            maxWidth: maxWidth,
            settings: settings,
            crop: crop,
            half: half,
            rightToLeft: rightToLeft
        )
        if let hit = cache.object(forKey: key) { return hit }

        guard let raw = source.image(at: index, maxWidth: maxWidth) else { return nil }
        let box = crop ? source.contentBox(at: index) : nil
        let output = ImageEnhancer.process(
            raw,
            settings: settings,
            cropBox: box,
            half: half,
            rightToLeft: rightToLeft
        ) ?? raw

        cache.setObject(output, forKey: key, cost: max(1, output.bytesPerRow * output.height))
        return output
    }

    /// 同步缓存探测：滚动重建单元格时，已渲染的页面可以在同一帧显示。
    func cached(
        source: PageSource,
        index: Int,
        maxWidth: CGFloat,
        settings: EnhanceSettings,
        crop: Bool,
        half: Int = 0,
        rightToLeft: Bool = true
    ) -> CGImage? {
        return cache.object(forKey: cacheKey(
            source: source,
            index: index,
            maxWidth: maxWidth,
            settings: settings,
            crop: crop,
            half: half,
            rightToLeft: rightToLeft
        ))
    }

    /// 设置变化或内存告警时整体清空。
    func removeAll() {
        cache.removeAllObjects()
    }

    /// 宽度按 32px 分桶：布局抖动一像素不该把整页扔掉。
    private func cacheKey(
        source: PageSource,
        index: Int,
        maxWidth: CGFloat,
        settings: EnhanceSettings,
        crop: Bool,
        half: Int,
        rightToLeft: Bool
    ) -> NSString {
        let bucket = Int(maxWidth / 32)
        return "\(source.identifier)|\(index)|\(bucket)|\(settings.hashValue)|\(crop)|\(half)|\(rightToLeft)" as NSString
    }
}
