package com.enhance.comic.engine.reader

import android.graphics.Bitmap
import com.enhance.comic.data.Enhancer
import com.enhance.comic.model.EnhanceSettings
import com.enhance.comic.render.PageProvider

/**
 * 解码 → 画质增强 的唯一入口。
 *
 * 白边裁切仍然由渲染器按 `contentBox` 在绘制时做（UV 裁切），
 * 管线不重复裁像素，避免布局比例和实际画面不一致。
 */
object PagePipeline {

    /**
     * 解码第 [index] 页并套用 [settings]。
     *
     * 返回 null 表示这一页根本解不出来（损坏文件 / 不支持的格式），
     * 调用方应标记为失败页而不是显示空白。
     */
    fun render(
        provider: PageProvider,
        index: Int,
        targetWidth: Int,
        settings: EnhanceSettings,
    ): Bitmap? {
        val decoded = try {
            provider.decode(index, targetWidth)
        } catch (_: Throwable) {
            null
        } ?: return null

        return try {
            Enhancer.process(decoded, settings)
        } catch (_: Throwable) {
            decoded
        }
    }
}
