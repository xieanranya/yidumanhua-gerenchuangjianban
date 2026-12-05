package com.enhance.comic.engine.reader

import android.graphics.Bitmap
import android.graphics.RectF
import com.enhance.comic.data.BookSession
import com.enhance.comic.render.PageProvider

/**
 * 把 PageSource 接回现有渲染器需要的 [PageProvider]。
 *
 * 行为和 ReaderScreen 里原来的匿名实现完全一致：`decode` 只解原图，
 * 增强仍由 PageCanvasView 统一做，避免两条路径重复处理同一页。
 */
class PageSourceProvider(private val source: PageSource) : PageProvider {

    override val pageCount: Int
        get() = source.pageCount

    override fun aspectOf(pageIndex: Int): Float =
        source.descriptor(pageIndex)?.aspect ?: BookSession.DEFAULT_ASPECT

    override fun displayAspect(pageIndex: Int): Float {
        val base = aspectOf(pageIndex)
        val box = source.contentBox(pageIndex) ?: return base
        val ratio = box.width() / box.height()
        if (!ratio.isFinite() || ratio <= 0.01f) return base
        return (base * ratio).coerceIn(0.08f, 12f)
    }

    override fun cropOf(pageIndex: Int): RectF? = source.contentBox(pageIndex)

    override fun decode(pageIndex: Int, targetWidth: Int): Bitmap? =
        source.decode(pageIndex, targetWidth)
}
