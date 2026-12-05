import Foundation
import CoreGraphics

/// 统一后的「页面描述」。
///
/// 布局只关心宽高比；名字和像素宽度留给调试、原始尺寸和以后的超分判断。
struct PageDescriptor {
    let index: Int
    let name: String
    /// width / height，构造时已做合法性兜底。
    let aspect: CGFloat
    let pixelWidth: Int

    init(index: Int, name: String = "", aspect: CGFloat, pixelWidth: Int = 0) {
        self.index = index
        self.name = name
        self.aspect = aspect.isFinite && aspect > 0.02 ? aspect : 0.7
        self.pixelWidth = max(0, pixelWidth)
    }
}

/// 阅读器与「页面从哪来」之间的唯一接口。
///
/// 本地压缩包、PDF、文件夹、以后接的在线章节，都只暴露这几个成员，
/// 阅读器和渲染器不再关心 ZIP / RAR / PDF / HTTP 的差别。
///
/// 第一阶段先用它包住现有的 `BookSession`：归档解析、页序、章节、白边扫描
/// 全部复用，保证新旧路径打开的是同一本书、同一页序。
protocol PageSource: AnyObject {
    /// 稳定标识，用于渲染缓存 key，避免两本书的同页码互相命中。
    var identifier: String { get }
    var pageCount: Int { get }
    var chapters: [Chapter] { get }

    /// 第 `index` 页的元信息；越界返回 nil。
    func descriptor(at index: Int) -> PageDescriptor?

    /// 自动裁白边的归一化内容框（原点左上）；nil 表示整页保留。
    func contentBox(at index: Int) -> CGRect?

    /// 解码到大约 `maxWidth` 像素宽的原图（尚未做增强 / 裁切）。
    func image(at index: Int, maxWidth: CGFloat) -> CGImage?
}
