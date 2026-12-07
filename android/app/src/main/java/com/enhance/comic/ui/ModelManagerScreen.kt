package com.enhance.comic.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.enhance.comic.data.ColorizeEngine
import kotlinx.coroutines.launch

/**
 * AI 上色模型管理（「我的」页入口）：两个模型（动漫 / 写实）的常驻下载管理——
 * 状态、进度、下载、删除。模型存在应用数据目录，下载一次永久生效；
 * 卸载 App 会清除（覆盖安装保留），删了随时可以在这里重新下。
 */
@Composable
fun ModelManagerScreen(onBack: () -> Unit) {
    val c = LocalColors.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val states = ColorizeEngine.downloadState.collectAsState().value
    val progress = ColorizeEngine.downloadProgress.collectAsState().value

    LaunchedEffect(Unit) { ColorizeEngine.refreshState() }

    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        SubTopBar("AI 上色模型", onBack)
        LazyColumn(
            contentPadding = PaddingValues(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(ColorizeEngine.Model.entries.size) { idx ->
                val m = ColorizeEngine.Model.entries[idx]
                val st = states[m.id] ?: ColorizeEngine.ModelState.Idle
                val pg = (progress[m.id] ?: 0f).coerceIn(0f, 1f)
                val sizeHint = if (m == ColorizeEngine.Model.ANIME) "约 117MB" else "约 59MB"
                val desc = if (m == ColorizeEngine.Model.ANIME)
                    "manga-colorization-v2 fp32 · 明快平涂" else "DDColor · 真实质感"

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(c.card2)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                "${m.label}模型 · $sizeHint",
                                color = c.fg,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                            )
                            Text(
                                desc,
                                color = c.fg3,
                                fontSize = 10.5.sp,
                            )
                        }
                        when (st) {
                            is ColorizeEngine.ModelState.Ready ->
                                Text("已下载", color = c.ok, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                            is ColorizeEngine.ModelState.Downloading ->
                                Text("${(pg * 100).toInt()}%", color = c.accent, fontSize = 11.sp)
                            else -> Unit
                        }
                    }

                    Spacer(Modifier.height(8.dp))

                    when (st) {
                        is ColorizeEngine.ModelState.Downloading -> {
                            LinearProgressIndicator(
                                progress = { pg },
                                modifier = Modifier.fillMaxWidth().height(4.dp)
                                    .clip(RoundedCornerShape(2.dp)),
                                color = c.accent,
                                trackColor = c.chip,
                            )
                            Text(
                                "下载中（$sizeHint，断点续传）…",
                                color = c.fg3,
                                fontSize = 10.5.sp,
                                modifier = Modifier.padding(top = 5.dp),
                            )
                        }
                        is ColorizeEngine.ModelState.Failed -> {
                            Text(
                                "下载失败：" + st.message,
                                color = c.bad,
                                fontSize = 10.5.sp,
                            )
                            Spacer(Modifier.height(7.dp))
                            MiniButton("重试下载（$sizeHint）", {
                                scope.launch { ColorizeEngine.download(m) }
                            }, accent = true)
                        }
                        is ColorizeEngine.ModelState.Ready -> {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                MiniButton("删除", {
                                    scope.launch { ColorizeEngine.deleteModel(m) }
                                })
                            }
                            Text(
                                "删除后看黑白漫画会要求重新下载，可随时在这里再下。",
                                color = c.fg3,
                                fontSize = 10.sp,
                                modifier = Modifier.padding(top = 6.dp),
                            )
                        }
                        else -> {
                            MiniButton("下载模型（$sizeHint，仅一次）", {
                                scope.launch { ColorizeEngine.download(m) }
                            }, accent = true)
                        }
                    }
                }
            }

            item {
                Text(
                    "模型保存在应用数据目录里，下载一次永久生效；「覆盖安装」升级不影响，"
                        + "但卸载 App 会清除，重装后在这里重新下载即可。",
                    color = c.fg3,
                    fontSize = 10.5.sp,
                    lineHeight = 15.sp,
                    modifier = Modifier.padding(horizontal = 2.dp, vertical = 4.dp),
                )
            }
        }
    }
}
