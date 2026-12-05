import Foundation
import CoreGraphics

/// 把现有的 `BookSession` 接到 `PageSource` 上。
///
/// 这里刻意不重写解压 / 页序 / 章节 / 白边扫描 —— 那些逻辑已经在 BookSession 里
/// 被大量真实书验证过。适配器只做转接，所以换成新引擎时页面结果不会变化。
final class LocalBookSource: PageSource {

    private let session: BookSession

    init(session: BookSession) {
        self.session = session
    }

    var identifier: String { "local:\(session.book.id.uuidString)" }

    var pageCount: Int { session.pageCount }

    var chapters: [Chapter] { session.chapters }

    func descriptor(at index: Int) -> PageDescriptor? {
        guard index >= 0, index < session.pageCount else { return nil }
        return PageDescriptor(
            index: index,
            aspect: session.aspect(at: index),
            pixelWidth: session.pixelWidth(at: index)
        )
    }

    func contentBox(at index: Int) -> CGRect? {
        session.cropBox(at: index)
    }

    func image(at index: Int, maxWidth: CGFloat) -> CGImage? {
        session.image(at: index, maxWidth: maxWidth)
    }
}
