package com.enhance.comic.engine.reader

import android.graphics.Bitmap
import android.graphics.RectF
import com.enhance.comic.data.Chapter

/**
 * 页面元信息。布局只关心 [aspect]，[pixelWidth] 留给「原始尺寸」和以后的超分判断。
 */
data class PageDescriptor(
    val index: Int,
    val aspect: Float,
    val name: String = "",
    val pixelWidth: Int = 0,
) {
    companion object {
        const val DEFAULT_ASPECT = 1f / 1.42f

        fun safeAspect(value: Float): Float =
            if (value.isFinite() && value > 0.01f) value else DEFAULT_ASPECT
    }
}

/**
 * 阅读器与「页面从哪来」之间的唯一接口。
 *
 * 现有的 [com.enhance.comic.data.BookSession] 已经处理 ZIP / RAR / PDF / 文件夹，
 * 这里先做适配；以后的在线章节、下载章节实现同一接口就能复用页面供给与缓存。
 */
interface PageSource {
    /** 稳定标识，用于缓存 key，避免两本书的同页码互相命中。 */
    val identifier: String
    val pageCount: Int
    val chapters: List<Chapter>

    /** 第 [index] 页的元信息；越界返回 null。 */
    fun descriptor(index: Int): PageDescriptor?

    /** 自动裁白边的归一化内容框；null 表示整页保留。 */
    fun contentBox(index: Int): RectF?

    /** 解码到大约 [targetWidth] 宽的原图（尚未增强）。 */
    fun decode(index: Int, targetWidth: Int): Bitmap?
}
