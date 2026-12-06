# Session 打开卡顿：turn 内分块渲染设计

日期：2026-11-13

## 背景与问题

打开一个历史会话时，UI 线程会被整段阻塞 1–2 秒，期间滚动、输入、拖动窗口全部无响应。
DevTools 导出（`test27.json`，debug 构建，240Hz）显示：

- 53/53 帧超预算；最差 #252 = 1484.8 ms（build 1466.4 ms），p95 539 ms。
- #252 单帧内 `AiTextPartView` / `_ExpandableHistoryMarkdown` / `MarkdownView` 各 rebuild
  237 次、`AiChainOfThoughtView` 232 次 —— 整段消息内容在同一帧里建出来。
- 布局热点为 `RenderFlex` / `RenderPadding` / `RenderPositionedBox` / `RenderMouseRegion`，
  叶子是 `RenderParagraph`。

对照真实数据（`sessions/369c4e16…`，6 MB transcript、1755 条 part 记录）：

| 项 | 数量 |
|---|---|
| 消息 | 36（17 user / 15 assistant / 4 system） |
| 最大单条 assistant 消息 | 1229 个 part（399 reasoning ≈2.2 MB、572 tool ≈1.8 MB、258 text ≈67 KB） |
| 逻辑 turn | 17（上述巨型消息与其 user 消息同属一个 turn） |

根因是三处叠加：

1. **虚拟化粒度是 turn**。`buildTurns`（`thread_turns.dart:11`）把 user + 之后所有
   assistant 消息合成一个 turn；`VirtualThreadViewport` 只按 turn 挂载
   （`virtual_thread_viewport.dart:789`），turn body 是一个 `Column`（`:725`）。
   一个 1229-part 的 turn 进入视口，就必须整体 build + layout，
   `clampUnmeasuredMounts` 的"最多 5 个未测量 turn"上限对它无效。
2. **assistant 内容不做预算裁剪**。`text_part_view.dart:135` 只对 user 消息做 preview
   clip；assistant prose 全量内联（`:358`）。巨型 turn 的 232 个 collapsed CoT 头
   加上 258 个 text part 形成约 490 个顶层组件，一次布局。
3. **打开后立刻铺满整个数据窗口**。桌面端 `retainMountedTurns + fillDataWindow`
   （`session_history_thread.dart:1332`）在打开后逐帧把窗口内所有 turn 挂满，持续
   产生 measure/setState churn。

用户要求：**点击打开后不能出现 1–2 秒的整段阻塞**；不接受折叠内容。

## 目标与非目标

**目标**

- 打开任意长度的会话，UI 线程不出现整段阻塞：单帧新增布局内容有上界（约半屏）。
- 打开过程中滚动、输入、拖动窗口始终有响应。
- 普通会话的视觉与交互与现状完全一致；不折叠、不裁剪任何可见内容。
- 不重复渲染：视口外的节点不创建 widget，滑出后按现有机制回收。

**非目标**

- 不做超大 turn 的折叠 / "点击展开"。
- 不改 markdown 组件树、不做 assistant 文本预览裁剪（后续独立优化）。
- 不做跨会话持久化测量高度（后续）。
- 不承诺 release 下的绝对帧时间，只保证阻塞有界、交互不中断。

## 决策

| 决策点 | 结论 |
|---|---|
| 虚拟化粒度 | turn 内部再按节点切 chunk，chunk 成为虚拟项 |
| 切点位置 | 只在 `groupMessageParts` 节点边界切；CoT 不劈叉；超大 text part 在其内部的 markdown 块/顶层行边界再切，围栏代码块内部绝不切 |
| 折叠 | 不做 |
| 打开填充 | 首帧只挂可见尾部窗口（钉住末尾时不取 overscan）；用户滚动后或挂载后约 500 ms 空闲才开闸 |
| 填充方向 | chunked 模式只向尾部（视口下方）预取；悬停在视口之上的 chunk 绝不提前挂载 |
| 填充节奏 | 仅在滚动进行中、且未钉住末尾时推进；每帧最多 1 个 chunk，由实测帧耗时决定是否继续 |
| 后台 tab | `_foreground == false` 时不填充 |
| 对外契约 | `onVisibleRange` 仍上报逻辑 turn 下标；`messageBuilder` 保留 |

## 架构

### 1. 分块模型（`thread_turns.dart`）

逻辑层 `ThreadTurn` 不变（branch、reveal、`owningUserTurnId` 均按它工作）。
视口内部新增渲染项：

```dart
class ThreadChunk {
  final String id;          // "<turnId>/<messageId>" | "<turnId>/<messageId>#<nodeStart>"
  final String turnId;      // 逻辑 turn
  final int turnIndex;      // 逻辑 turn 下标（对外映射用）
  final String messageId;
  final int partStart;      // 节点对齐
  final int partEnd;
  final int startOffset;    // 首 part 的字符起点（仅 text 片内切时 > 0）
  final int endOffset;      // 尾 part 的字符终点（-1 = 直到 part 末尾）
}
```

分块规则：

- 只切 `AiRole.assistant` 消息；user/system 消息保持整条一个 chunk。
- 用 `groupMessageParts(parts, shouldFold: null)` 得到最粗节点边界；在该边界上累计
  `estimateNodeHeight` 估算高度，达到一屏内预算（约 800 px）或 12 个节点（先到为准）
  切一段。粗边界必然是实际渲染（可能更细）的节点边界，因此不会产生重复 CoT 头。
- 节点边界切不动一个"文档级"的超大 text part（它本身就是一个节点）。因此
  `AiTextPart` 先按行扫描成可切单元：围栏之外的空行之后是强切点，围栏之外的顶层
  非缩进行起点是弱切点；按强切点打包成约 500 px 的片段，仍超过 750 px 的片段再在最
  近的弱切点细分。片段以 `(startOffset, endOffset)` 表达，切片因此可以落在一个 part
  内部；围栏代码块（``` / ~~~）内部永远不切，避免渲染出半截代码块。
- `estimateNodeHeight` 为纯函数：text 按列宽估算行数（CJK 字符按 2 列）再乘行高，
  CoT header 固定 34 px，tool 节点固定预览高度。上限只作保护（200000 px），不做
  实用封顶：估算决定未测量切片在视口中的占位，压低上限会把一个 70k px 的 part 承诺
  成 12k px，实测时再一次性纠正 60k px。首帧后由现有 `TurnHeightCache` 实测修正。
  估算偏大只会让布局把偏移向尾部收缩，偏小则会在实测时把视口上方内容推高——两者都
  会产生肉眼可见的位移，因此 CJK 正文必须按双宽估算。
- 流式尾段：最后一个 chunk 的 `partEnd` 随 part 追加增长，`id` 不变；内容 identity
  变化只失效该 chunk 的高度缓存与 body 缓存。

"每帧挂载量有界"对能被节点边界或片段边界切开的正文成立，剩下的唯一例外是不可拆分
的单段结构：一段由 `groupMessageParts` 折叠成单个 chain 节点的 reasoning/tool run
（估算按 1 个节点约 34 px，但整段 part 都落在同一个 chunk 里），以及单个超过目标的
围栏代码块（围栏内不切）。口径上只承诺逐帧有界，不承诺单段 part 数小。

### 2. 视口（`virtual_thread_viewport.dart`）

- `_turns` → `_chunks`；高度缓存、`clampUnmeasuredMounts`、retain、offstage cache、
  `FrozenSize` 全部以 chunk 为单位。分块结果经 `MessageChunkCache` 复用，消息列表
  重建时不会重新切分未变化的轮次。
- 每个 chunk 自带一个 `RepaintBoundary` 图层（滚动时移动图层而不是重录所有切片），
  放在 `FrozenSize` 内部：`FrozenSize` 持有列表级 GlobalKey，若在它外面再包一层无
  key 的 widget，列表增删时 key 匹配失败，整个切片子树会被反复 deactivate/activate
  （动画期间表现为无谓的 rebuild）。
- 新增可选 `chunkMessageBuilder(BuildContext, AiMessage, AiPartRange)`；`AiPartRange`
  是 ai_message_ui 内的值类型 `(start, end, startOffset, endOffset)`（part 半开区间，
  offset 表达 part 内的字符切片），为空时每个消息退回整条 `messageBuilder`（旧行为，
  包外用法不破）。
- 内容 identity = 消息 identity + `[partStart, partEnd)` + `buildKey` 命中情况；
  `_identityByTurnId` 按逻辑 turn 记录，turn 内容变化时失效该轮所有 chunk 的 body 与高度。
  范围或 offset 变化时同时失效该 chunk 的实测高度。
- 对外映射：
  - `onVisibleRange` 上报 `chunk.turnIndex`，保持 `owningUserTurnId` 等消费方语义不变。
  - `revealMessageId` 定位到包含该消息的第一个 chunk，用 chunk 高度求 offset。
  - `buildKey`/`bodyCacheKeyForTurn` 只影响包含对应消息的 chunk。
- `keepAlive`/retain/fill 的窗口计算继续复用，只是单位换成 chunk。

### 3. 渲染（`ai_message_view.dart` / `ai_message_parts.dart`）

- `AiMessageView` 新增可选 `partRange`；只把 `message.parts[start..end]` 传给
  `AiMessageParts`，后者现有的节点缓存与分组逻辑不变。带 offset 时，首/尾为 text
  part 的切片先裁出子串再渲染（`SelectionArea` 在外层，跨段选择不受影响）。
- chrome 由消息自身判断：`start > 0 || startOffset > 0` 时隐藏状态条、时间戳、操作栏；
  `end < parts.length || endOffset >= 0` 时去掉底部 `messageSpacing`；续接在同一个
  text part 内的切片也不加顶部 part 间距。首末段拼接后与现状视觉一致。

### 4. 打开与填充预算

- 保留"先占位 → 跳到末尾 → 再挂载"（`_mountTurns`）路径；首帧只挂可见尾部窗口。
- `fillDataWindow` 的启动条件改为：首次用户滚动后，或首帧挂载完成后约 500 ms 内没有
  用户交互（一次性定时器，交互则取消）；每次最多补 1 个 chunk。
- **填充只在滚动进行中推进**（chunked 模式）：`allowFill` 只是闸门，真正推进还要求
  `ScrollPosition.isScrollingNotifier` 为 true（拖动 / fling / 惯性）且未钉住末尾。
  静止时后台挂载 chunk 会实测出与估算不同的高度，改变视口上方文档高度；而贴底的重新
  定位只能发生在 post-frame 回调里（晚于 paint），于是每帧都先画出偏移后的画面再弹回，
  表现为打开后持续上下抖动。
- **chunked 模式的预取只在尾部**：视口下方多挂 overscan + 填充的 chunk 是安全的——
  它们都在偏移之下，实测高度变化只影响 `paddingBottom`，不会移动已画出的内容。
  视口上方则相反：挂载一个未测量的 chunk 就是把估算换成实测，`paddingTop` 一变，
  整屏内容立刻平移（日志里单次偏差可达数百到数千 px），宿主只能在下一帧事后纠正。
  因此 chunked 模式下 `aboveOverscan` 恒为 0，填充也只向 `lastIndex` 方向扩展；
  用户向上滚动时，chunk 只在真正进入视口时才挂载。retain 保留的、已经测量过的上方
  chunk 不受影响（它们不再产生纠正）。
- **钉住末尾时不做任何预取**：`suppressMeasureScrollCorrection`（stick-to-end /
  锚点恢复）为 true 时 overscan 取 0，只挂可见尾部窗口。
- **开闸后不再按冷启动预算裁剪窗口**：`clampUnmeasuredMounts` 只用于未开闸的冷打开，
  否则用户滚到历史深处时窗口会被截断在视口之内，滚动变得一顿一顿。
- 新增 `MountBudget`（ai_message_ui 内部）：
  - 用 `SchedulerBinding.addTimingsCallback` 维护最近帧 build+raster 的 p90；
  - `hasHeadroom`（p90 < 软预算，默认 12 ms）时允许继续填充，超预算暂停；
  - 测试环境拿不到 timings 时默认 `hasHeadroom == true`。
- 用户主动滚动触发的挂载优先，但仍以 chunk 为粒度；单次最多约半屏内容。
- `_foreground == false`（后台 tab / `TickerMode` 关闭）时完全不填充。

## 兼容性与降级

- 公共 API 只新增：`VirtualThreadViewport.chunkMessageBuilder`、`AiMessageView.partRange`。
- `chunkMessageBuilder` 为 null 时退化为"一条消息一个 chunk"，行为与现状一致。
- 估高不准由既有 `_onTurnMeasured` 纠正路径处理；scroll correction 语义不变。
- 现有测试若断言 turn 级挂载数量，需改为 chunk 级断言。

## 测试计划

- 单元（`thread_turns` / chunk builder）：节点边界切分、id 跨帧稳定、流式追加只失效
  尾段、`estimateNodeHeight`、CoT 不劈叉。
- Widget（`virtual_thread_viewport`）：1200-part 合成消息首帧只构建视口附近 chunk；
  滚动后按需挂载；CoT 头数量不变；reveal / retain / keepAlive 语义不变；
  `onVisibleRange` 仍返回逻辑 turn 下标。
- 集成（tag `performance`）：合成巨型 turn 的打开 harness，断言首帧构建的 part 组件数
  不超过 chunk 上界；profile 前后对比用
  `analyze_performance_json.dart --compare`。
- 回归：现有 viewport、visible-range、keep-alive、session history 测试。

## 验收标准

- 打开含 1229-part turn 的会话：首帧构建的 part 组件 ≤ 视口 + 1 个 chunk；打开过程中
  无单帧挂载超过 1 个新 chunk 的情况。
- 打开全程可连续滚动、输入、拖动窗口；后台 tab 不产生填充帧。
- 普通会话的布局、间距、操作栏、选择行为与现状一致。
- profile 构建下重录 trace，最差帧 build 时间相对现状显著下降（目标 < 300 ms，
  以实际测量为准），且不出现 1 s 级单帧。

## 风险

- `AiMessageView` 的 chrome 抑制若漏项，切片处会出现重复头像/间距——用首末段拼接的
  golden/widget 断言覆盖。
- chunk id 与逻辑 turn 的映射若错位，会影响大纲/visible owner——单元测试固定映射。
- 软预算 12 ms 在 debug 下必然超；该预算只在 release/profile 有意义，debug 下以
  chunk 上界保证有界，不追求 60fps。
