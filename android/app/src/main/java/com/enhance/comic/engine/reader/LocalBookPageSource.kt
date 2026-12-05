package com.enhance.comic.engine.reader

import android.graphics.Bitmap
import android.graphics.RectF
import com.enhance.comic.data.BookSession
import com.enhance.comic.data.Chapter

/**
 * [BookSession] 的 PageSource 适配器。
 *
 * 不重复实现归档解析 / 页序 / 章节 / 白边扫描，保证新旧路径打开的是同一本书、
 * 同一页序、同一套裁边结果。
 */
class LocalBookPageSource(private val session: BookSession) : PageSource {

    override val identifier: String
        get() = "local:" + session.book.id

    override val pageCount: Int
        get() = session.pageCount

    override val chapters: List<Chapter>
        get() = session.chapters

    override fun descriptor(index: Int): PageDescriptor? {
        if (index !in 0 until pageCount) return null
        return PageDescriptor(
            index = index,
            aspect = PageDescriptor.safeAspect(session.aspectOf(index)),
        )
    }

    override fun contentBox(index: Int): RectF? = session.cropOf(index)

    override fun decode(index: Int, targetWidth: Int): Bitmap? =
        session.decode(index, targetWidth)
}
