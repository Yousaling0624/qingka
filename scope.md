# 轻卡 QingKa — v1 Scope

自用优先的 Android 减脂/热量记录 App。Flutter + Windows 工具链；本地优先；架构保留以后上架的可能。

## 已定决策

- **名字**：轻卡（QingKa），包名 `com.yousa.qingka`
- **平台**：Android 优先（OnePlus 13T / ColorOS），iOS 后续
- **语言**：中文单语言；食物库以中式为主
- **日界线**：00:00
- **首页主信息**：四环能量/宏量进度 + “还可吃”热量；7 天缺口在首页迷你柱与趋势页呈现
- **份量单位**：克 + 家常单位（碗/份/个/勺），克为基准
- **下一餐推荐**：1 个主推荐 + 2 个替换，支持“换一换”，可直接记入
- **数据**：本地 SQLite，无账号；加密导出/导入；可选 WebDAV 备份；实时云同步 v2
- **设计**：国产手机健康 App 风格的中性 Bento 卡片；深浅双主题/跟随系统；雾蓝默认强调色 + 数据色；仅浮动底栏使用背景模糊

## v1 必须

### 1. 记录
- 手动：食物库搜索（中文/拼音）、最近/常吃、自定义食物；输入菜名可先查本地库或让 AI 估算营养，用户不必手动填营养值；克 + 家常单位。
- 拍照：1–2 张 → 云端视觉模型识别 → 结果卡片（菜品、克数区间、热量/蛋白/脂肪/碳水/钠、置信度）→ 可改菜名/克数/营养 → 记入餐次；识别成功的菜品加入本地食物库，并按模型返回的 bbox 裁切菜品缩略图。
- 餐次：早餐/午餐/晚餐/加餐；夜宵可选（默认关）。
- 拍照失败/无网络/无 key：回退手动搜索，不阻塞记录。

### 2. 目标
- 热量 + 蛋白质/脂肪/碳水/钠。
- 默认：蛋白质 1.6 g/kg、脂肪 0.8 g/kg、碳水补足剩余热量、钠 ≤2000 mg；全部可改。热量紧张时先降脂肪（最低 0.6 g/kg），再降蛋白（最低 1.2 g/kg），保证碳水可用。
- 目标模式：目标体重 + 每周速度（默认 −0.5 kg/周）或固定每日缺口。
- 自动计划：有 AI Key 时由 AI 结合 BMR、完整日活动均值、每周目标、当前目标与近 14 天饮食/体重记录生成热量、宏量和每日缺口；无 Key 或失败时用本地公式。同一天缓存结果，记录饮食不触发目标跳动。
- 安全下限：不低于 1200 kcal（女）/1500 kcal（男）。BMR 只用于计算 TDEE，不作为摄入下限；摄入低于 BMR 时，缺口由饮食和活动共同创造。
- 训练日 v1 不区分；看周均趋势。

### 3. 首页
- 大 Bento 卡片：四环能量/宏量进度 + 还可吃（主数字）+ BMR/活动。
- 拆解：基础代谢 / 活动消耗 / 摄入 / 缺口；数据滞后标注“待更新”。
- 四项宏量进度（蛋白/脂肪/碳水/钠；钠标“估算”）。
- 下一餐推荐卡片；断食窗口倒计时；快捷记录入口；中央相机 FAB。

### 4. 热量消耗
- 数据源优先级：Health Connect（`health` 包）→ 健康通知（华为运动健康等，需系统「通知使用权」）→ Gadgetbridge 导出/数据库 → 华为 root hook（可选，独立模块）→ 手动/估算。
- 通知读取只处理健康 App 白名单（`com.huawei.health` 等），原文仅存应用私有存储、按天清理；解析为当日累计步数/活动热量，不做累加。
- 口径：BMR 优先取 Health Connect 的基础代谢记录，缺失时用 Mifflin-St Jeor 公式；总消耗 = 活动 + 基础代谢，避免重复计算。
- 手表/健康数据未同步：用最近 7 天均值估算，标“待更新”，下拉刷新。
- 必须有 demo/手动数据模式，没手表也能开发和演示。

### 5. 下一餐推荐
- 规则引擎（v1 不用 LLM 推荐）；输入：剩余热量/宏量、当前时间、断食窗口、饮食偏好、最近重复。
- 输出：1 主 + 2 替换；每个 2–4 个食物/菜品 + 克数 + 热量/宏量 + 一行理由。
- 只从食物库/食谱库选，保证营养数据可靠；标注“即食/需做”。
- “换一换”在候选池内重排；可一键记入，也可自己改。

### 6. 轻断食 / 一日三餐
- 仅 16:8（12:00–20:00，可改开始时间，结束时间自动 +8 小时）；方案分「吃三餐（30/40/30）」与「吃两餐（40–50/50–60）」。
- 三餐模式可切换；宽松模式：窗口外可记录，只提示不拦截。
- 提醒默认关，可在设置开启。
- 5:2 / 复杂断食放 v1.1。

### 7. 体重 / 趋势
- 手动体重 + Health Connect（如有）。
- 7 日移动平均、目标线；缺口/宏量周月图。

### 8. 设置
- 目标、健康数据源（Health Connect / 健康通知）、AI 模型（OpenAI-compatible base URL/key/model、预设、测试连接）、断食、通知、备份/导出、关于。

### 9. 数据与食物库
- Drift/SQLite；UUID、`updated_at`、tombstone，为以后同步留路。
- 种子库：USDA FDC（CC0）+ 台湾 TFDA（OGDL）+ HowToCook（Unlicense）+ 自建中式菜品；目标 1,200–2,500 条。
- 不打包《中国食物成分表》或其 OCR 镜像；Open Food Facts 作为独立条码层（UI v1.1）。
- 食谱 schema 从第一天支持“多食材 + 每份营养”；导入 UI v1.1。

### 10. 设计
- 大圆角 Bento 卡片（24dp）、浮动胶囊底栏（中央 48dp 相机在栏内）、大标题折叠。
- 深浅双主题/跟随系统；雾蓝默认，强调色可由 6 个预设或自定义种子派生，自动保证文字对比度。
- 卡片与弹层实色，仅底栏使用 28dp 背景模糊；可在设置关闭。
- 数字使用随包 Manrope + tabular figures；动效遵循平台并尊重「移除动画」。

## v1 不做

- 食谱导入 UI（schema 先支持，UI v1.1）
- 5:2 / 复杂断食
- 实时多设备云同步
- LLM 推荐（v1 规则引擎；AI 只做识别/文案）
- 上架合规/隐私政策/账号体系
- 条码扫描 UI（v1.1）
- 社交/排行榜/运动计划/饮水/睡眠

## 技术栈

- Windows Flutter 3.47.9 / Dart 3.13.7；JDK 25 LTS；Android SDK 37；项目在 `C:\dev-toolchain\projects\qingka`（WSL 软链 `/home/yousa/project/qingka`）。
- Riverpod + Drift + go_router + fl_chart + health + permission_handler + camera/image_picker + flutter_local_notifications + workmanager + flutter_secure_storage + dio + freezed/json_serializable + intl + uuid + path_provider + share_plus/file_picker。
- AI：OpenAI-compatible `/chat/completions`；默认 Qwen3-VL-Plus（DashScope），Qwen3-VL-Flash 初筛；JSON + 区间 + 人工确认；图片 768–1024px、JPEG 80；失败重试/降级；App 侧不设调用上限。
- 健康数据：Health Connect 优先；Gadgetbridge 文件/DB 备选；root hook 独立模块（可选，不随 App 分发）。

## 风险 / 待验证

- 一加 13T 国行是否有 Health Connect（`com.google.android.apps.healthdata`）；若无，走健康通知、Gadgetbridge 导出/DB 或 root hook。
- 华为运动健康通知文案随版本/机型变化；需要真机验证并维护关键词规则，无法识别时回退演示/估算。
- Gadgetbridge GT4 支持为 “Mostly supported”；与华为运动健康共存可能冲突；需实测。
- 拍照识别卡路里误差约 20–25%；UI 必须显示区间 + 人工确认。
- 底栏背景模糊在 Android 上的性能；需真机验证，且可关闭。
- 华为数据滞后；缺口需“先估算后修正”。

## 下一步

1. 你确认这页 scope。
2. `flutter create`（org `com.yousa`，项目名 `qingka`，Windows 目录）。
3. 主题 token/Bento 组件、数据模型、种子库、首页/记录/趋势/设置骨架。
4. 接 Health Connect + demo 数据；接 AI 配置与拍照流程。
5. 构建 APK；真机测试（需要把 OnePlus 13T 连到 Windows adb）。
