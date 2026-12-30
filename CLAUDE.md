# CLAUDE.md

本文件面向在本仓库工作的 AI/开发者，说明项目结构、约定和不可违反的工程规则。人类协作流程见 [CONTRIBUTING.md](CONTRIBUTING.md)，产品范围见 [scope.md](scope.md)。

## 项目简介

轻卡（QingKa）是一个本地优先的 Android 饮食记录 / 减重 App：记录每日热量、蛋白质、脂肪、碳水、钠，展示热量缺口、下一餐推荐、轻断食窗口和趋势。界面为中文单语言、深浅双主题的中性 Bento 健康 App 风格。

- 包名：`com.yousa.qingka`
- 技术栈：Flutter 3.47.9 / Dart 3.13.7、JDK 25 LTS、Riverpod 3、Drift + SQLite、go_router、fl_chart、Health Connect
- 数据策略：默认只存本机 SQLite；AI API Key 存在 Android 安全存储，不写入备份
- 健康数据：Health Connect 优先；Android 通知使用权可读取华为运动健康等健康 App 通知中的步数与活动热量（通知原文只存应用私有 SharedPreferences，按天清理）
- 当前版本：`1.0.0+1`（Android 优先）

## 目录结构

```text
lib/
├── main.dart / app.dart       # 入口、MaterialApp、主题与路由装配
├── core/
│   ├── db/                    # Drift 表定义、AppDatabase、生成的 app_database.g.dart
│   ├── models/                # 领域模型、SettingsKeys、断食计划/状态、AI 结果模型
│   ├── services/              # AI 连接/识别/菜名估算、食物库与缩略图、AI 推荐、每日文案、备份、健康数据与通知读取、本地推荐引擎
│   ├── theme/                 # AppTokens、AppTheme、AppMotion、底栏玻璃/弹层（glass.dart）
│   ├── utils/                 # 营养计算（nutrition.dart）、日期与格式化（dates.dart）
│   ├── widgets/               # SectionHeader、ProgressBar、EmptyState、SettingsTile 等公共组件
│   ├── providers.dart         # 所有 Riverpod Provider / Notifier 的集中注册
│   └── router.dart            # go_router 路由表
└── features/
    ├── home/                  # 首页、缺口环、推荐卡片
    ├── log/                   # 记录页、添加食物、自定义食物、拍照识别流程
    ├── onboarding/            # 首次使用引导
    ├── settings/              # 资料、目标、AI、健康、断食、备份
    ├── shell/                 # RootGate、Splash、底部导航壳
    └── trends/                # 7/14/30 天缺口与体重趋势
```

测试目录与 `lib/` 对应，例如 `test/core/utils/nutrition_test.dart`、`test/features/log/log_screen_test.dart`。

## 状态管理与命名规范

### Riverpod

- 公共 Provider 统一放在 `lib/core/providers.dart`，页面内不要新建全局可变状态。
- `build` 中用 `ref.watch`，事件回调中用 `ref.read`。
- Notifier 命名：`XxxNotifier`；Provider 命名：`xxxProvider`；服务命名：`XxxService`；页面命名：`XxxScreen`。
- 数据流优先使用 `StreamProvider`（Drift watch）或 `FutureProvider`；派生数据用 `Provider`。
- 不要在 widget 中直接实现业务计算；能下沉到 `core/utils/` 或 `core/services/` 的纯逻辑应下沉，方便测试。

### Drift

- 表定义在 `lib/core/db/tables.dart`，数据库访问方法集中在 `lib/core/db/app_database.dart`。
- `app_database.g.dart` 是生成文件，**不要手改**。修改表后运行：

```bash
dart run build_runner build --delete-conflicting-outputs
```

- 改表时必须同时考虑 `schemaVersion` 与迁移策略；当前为 schema v1。

### 路由与主题

- 路由集中在 `lib/core/router.dart`，新增页面通过 `GoRoute` 注册。
- 颜色使用 `AppColors` / `ColorScheme`，主题在 `lib/core/theme/app_theme.dart`。
- Bento 卡片与通用控件优先复用 `lib/core/widgets/bento.dart`；浮动底栏与实色弹层使用 `lib/core/theme/glass.dart`。
- 根页面使用 `AppPageScaffold` 的大标题滚动框架；二级页使用 `AppDetailScaffold` 的 52dp 紧凑标题栏与可选固定底部操作。
- 页面通用间距使用 `lib/core/widgets/common.dart` 中的 `pagePadding` 和公共组件。

## Agent 工作方式

- 细分、机械或长时间占用窗口的工作（批量检索、全量测试 / 构建、日志排查等）优先交给 subagent 执行；主会话只保留结论、关键片段和文件路径，避免上下文过长导致质量下降。
- 相互独立的子任务可以并行派发多个 subagent；要求 subagent 只回传精简报告，不要把大段源码、完整日志或整个文件内容带回主会话。
- 主会话负责方案、关键决策、代码编辑和最终验收；触发 GitHub Actions 后直接回复用户，不监听、等待或轮询构建结果（构建与 Release 由用户自行查看）；其他长时间等待（外部状态轮询等）交给 subagent。
- 默认交付：每次任务完成并通过对应质量门禁后，自动提交并推送 `main`（如使用独立分支，同时推送当前分支），无需再次征求确认；触发 CI 后直接回复用户。

## 常用命令

通用命令（Flutter 已在 PATH 中时）：

```bash
flutter pub get
flutter analyze
flutter test
flutter test --coverage
dart format .
flutter test --update-goldens          # 生成 / 更新 Golden 截图（本地自查用）
flutter run -d emulator-5554
flutter run -d chrome                  # Web 预览（需先启用 web 平台）
flutter run -d web-server              # 无浏览器 Web 预览
flutter widget-preview start           # 组件预览（若当前 Flutter 版本支持）
flutter build apk --debug
dart run build_runner build --delete-conflicting-outputs
```

本机是 Windows Flutter 工具链 + WSL 工作区。不要在 WSL 里直接运行 Linux Flutter 编译；通过 Windows 侧执行：

```bat
cd /d C:\dev-toolchain\projects\qingka
C:\dev-toolchain\flutter\bin\flutter.bat pub get
C:\dev-toolchain\flutter\bin\flutter.bat analyze
C:\dev-toolchain\flutter\bin\flutter.bat test
C:\dev-toolchain\flutter\bin\flutter.bat build apk --debug
```

Web 预览与 Widget Previewer 同样通过 Windows 侧 Flutter 运行；不要在 WSL 内启动 Linux Flutter。

从 WSL 调用时：

```bash
/mnt/c/Windows/System32/cmd.exe /c "cd /d C:\dev-toolchain\projects\qingka && C:\dev-toolchain\flutter\bin\flutter.bat analyze"
```

如果 `dart.bat format` 因 Windows 侧缺少 git 报错，可直接用 SDK：

```bash
/mnt/c/Windows/System32/cmd.exe /c "cd /d C:\dev-toolchain\projects\qingka && C:\dev-toolchain\flutter\bin\cache\dart-sdk\bin\dart.exe format ."
```

## UI 预览与验证流程

UI 开发与调整**禁止默认走「编译 APK → 安装模拟器/真机 → 查看」的慢流程**。优先使用热重载、Widget Previewer、Golden Test 或截图自查；只有满足「必须上真机」的条件时才构建原生包。

### 核心原则

- 先预览、后编译：能用热重载 / widget 测试 / Golden 验证的改动，不构建 APK。
- 验证要有证据：没有预览截图、Golden 图片或 widget 测试结果，不得声称「UI 已完成」。
- 预览隔离：为预览新增的 mock、条件导入或测试壳不得改变 Android 正式逻辑，也不得删除原生功能代码。

### 按场景选择预览方式

1. **日常 UI 调整（布局、颜色、间距、文案）**
   - 本仓库当前默认：用 Golden Test / widget 测试截图自查，辅以 Widget Previewer（需当前 Flutter 版本支持）。
   - 启用 Web 平台并经用户同意后：优先使用 `flutter run -d chrome` 或 `flutter run -d web-server`，保持进程常驻；改完代码用热重载（`r`）或热重启（`R`），不要每次改动都重新 `run`。
   - 本仓库当前未启用 Web 平台（无 `web/`），且健康、通知、安全存储等插件不支持 Web。启用 `web/`、为预览做条件导入或 mock 属于工程变更，需先说明并取得用户同意，不得擅自执行。
2. **单个组件 / 单个页面**
   - 优先使用 Widget Previewer：给组件添加 `@Preview()` 注解，运行 `flutter widget-preview start`（需当前 Flutter 版本支持）。
   - 组件需覆盖：正常、空数据、加载中、错误、超长文本、深色模式。
   - 若项目已引入 Widgetbook，则在其中为组件新增对应 use case；新增预览类依赖需说明用途。
3. **AI 自行确认视觉效果**
   - 编写 Golden Test（`matchesGoldenFile`），运行 `flutter test --update-goldens` 生成 PNG，再用 Read 工具查看是否溢出、对齐、遮挡、颜色、文字截断。发现问题继续修改并重新生成，直到符合预期再汇报。
   - 也可用 Chrome / Playwright 对 Web 运行结果截图自查。
   - 测试环境默认字体不含中文字形，中文可能显示为方块。仓库目前只有 Manrope，没有 CJK 字体资源；`FontLoader` 需要先有可用的中文字体文件。确需在 Golden 中检查中文排版时，先说明并取得同意再引入中文字体资源或预览依赖；否则改用 Web / 真机截图确认中文排版。
   - 一次性自查截图放 `build/`（不入库）；长期回归 Golden 放 `test/**/goldens/` 并入库。
   - Golden 产物与宿主平台、Flutter 版本相关：仓库 CI 在 Linux 跑 `flutter test`，本机在 Windows。仅用于本地自查的 Golden 应通过平台条件跳过或单独命令运行，避免跨平台像素差异卡住门禁；若要纳入 CI，必须在 CI 同环境生成并比对。
4. **适配性检查**
   - 至少检查：小屏 360×640、常规屏 390×844、平板/大屏、字体缩放 1.0 / 1.5、浅色 / 深色模式。
   - 可用 Golden / widget 测试参数化（`tester.view.physicalSize`、`MediaQuery` textScaler）或 `device_preview`（引入需说明用途）。
5. **只有以下情况才允许构建 Android/iOS 包并在模拟器/真机验证**
   - 涉及原生插件或平台通道（相机、定位、推送、蓝牙、通知、权限、支付等）
   - 涉及平台特有行为（状态栏、手势导航、键盘行为、后台保活等）
   - 性能、动画流畅度需在真机确认
   - 发版前的最终验收

   构建前必须先说明为什么 Web / 桌面 / widget 测试无法验证该改动。

### 工作流程

1. 改代码 → 2. 热重载或截图自查 → 3. 修正问题 → 4. 通过 `flutter analyze`、格式化与相关测试（最终提交仍需完整质量门禁） → 5. 汇报。

### 禁止事项

- 禁止为了看一个样式改动而完整编译安装 APK。
- 禁止在没有任何预览或截图的情况下声称「UI 已完成」。
- 禁止为了让 Web 预览能跑而删除或破坏原生功能代码；插件在 Web 不可用时用条件导入或 mock 隔离，不要改动正式逻辑。

### 完成汇报格式

每次 UI 改动完成后说明：

- 使用了哪种预览方式
- 检查了哪些状态 / 尺寸 / 主题
- 是否需要用户在真机上再确认（以及原因）

## 硬规则

1. **主题 token 优先**：新增或修改代码中的颜色、字号、间距、圆角必须来自主题 token / 公共组件，禁止硬编码。存量代码仍有字面量，这是已知技术债；不要借无关改动做全量重构。
2. **自动修复发现的问题**：不得为无关需求改动业务逻辑、数据模型或界面行为，除非用户明确要求；但发现 bug（包括未修改的存量问题）时直接自动修复并补充测试或验证，不要只记录到报告。
3. **质量门禁**：每次改完必须运行 `flutter pub get`、`dart format --set-exit-if-changed .`、`flutter analyze`、`flutter test`，全部通过才算完成；格式化使用 `dart format .`。
4. **不得提交任何密钥**：API Key、Token、签名文件、`.env`、`key.properties` 一律不得入库。AI Key 只通过 App 内「我的 → AI 功能」写入系统安全存储。
5. **生成文件不手改**：Drift 生成文件只通过 build_runner 更新。
6. **测试跟随结构**：单元测试放 `test/` 对应目录；关键页面补 widget 测试，使用 Provider overrides，不依赖真实数据库或插件。
7. **依赖克制**：不引入未使用的依赖；新增依赖需说明用途，Dependabot 每周检查。
8. **提交纪律**：一个阶段一个提交，格式化单独提交；提交信息使用 `docs:` / `chore:` / `test:` / `ci:` / `style:` 等前缀。
9. **自动推送 main 与 CI**：每次任务完成并满足对应验证 / 质量门禁后，默认自动提交并推送 `main`（无需再次确认；在独立分支工作时同时推送当前分支），触发 GitHub Actions 后直接回复用户；不要监听、等待或轮询构建结果，构建与 `latest` Release 由用户自行查看。不得 force push 或改写远端历史，推送前先确认 `origin/main` 已同步。
10. **UI 预览先行**：UI 改动必须按「UI 预览与验证流程」先做快速预览 / 截图自查并提供预览证据，禁止为了查看样式改动而编译安装 APK；只有原生插件、平台特有行为、真机性能或发版验收才构建真机包。

## AI 功能与 API Key

- 入口：App 内「我的 → AI 功能」，填写 Base URL、API Key，通过 `/models` 拉取或手填模型，先「测试连接」再保存。
- 预设：DeepSeek（默认 `https://api.deepseek.com/v1` + `deepseek-chat`）、OpenAI（`https://api.openai.com/v1`）、自定义；旧 Qwen/DashScope 配置按「自定义」继续可用。
- Base URL 规范：支持 `http://` 与 `https://`（本机/可信局域网可用 http，界面提示密钥明文传输）；用户输入裸域名或 `/v1` 都统一为单个 `/v1`；模型列表 `GET {base}/models`，对话 `POST {base}/chat/completions`，Header 为 Bearer Key。
- 不设置 App 侧调用上限：额度与限流由服务商负责；`/models` 与失败请求都不计数。避免本地计数阻塞记录流程。
- 能力：拍照识别（结果可改菜名、份量、营养；按模型返回的 bbox 裁切菜品缩略图；前置离线 OCR 扫包装文字）、一句话记录（自由描述 → AI 解析成食物/份量/餐次，支持多轮增删改；营养优先查本地食物库及家常单位换算，查不到才用 AI 估算，无 Key 返回演示结果）、按菜名查本地食物库或让 AI 估算营养、AI 下一餐推荐（失败回退 `RecommendationEngine`）、首页每日问候与提示（按日期、时段与当日记录缓存 `ai.copy.*`，记录变化后自动刷新，失败用确定性兜底）。
- 前置离线 OCR（`lib/core/services/photo_ocr_service.dart`）：使用 `google_mlkit_text_recognition`（`TextRecognitionScript.chinese`）；插件将 `text-recognition-chinese` 标为 `compileOnly`，因此 `android/app/build.gradle.kts` 显式 `implementation("com.google.mlkit:text-recognition-chinese:16.0.1")` 离线打包中文模型，不依赖 Google Play 服务。`PhotoOcrService.extractText` 带 3 秒超时，非 Android/iOS、测试环境（未注入 `recognizeRaw`）或异常时静默返回空串；`cleanOcrText` 去条码/纯数字/配料与日期噪点并截断至 240 字；`extractOcrFoodCandidates` 结合品牌别名、英文品名映射（如 `WHOPPER`→`皇堡`）与 `FoodNameMatcher.matchTopK` 召回包装商品（如 `WHOPPER 大皇堡 3 2 辣 BURGER KING` → `汉堡王大皇堡（天椒）`）。
- 端侧拍照解耦 Prompt 与多路食物库融合：本地模型拍照使用 `AiPrompts.localPhotoSystem` / `localPhotoInstruction({ocrText})`（不改动云端 `AiPrompts.system` / `photoInstruction`），不再要求输出 5 项营养数字，改为输出 `name` / `alternatives`（≤2 备选菜名）/ `unit` / `quantity` / `grams` / `confidence` / `bbox`，OCR 文本非空时自动拼入提示。`AiFoodItem` 新增 `alternatives`、`toJson`/`fromJson`。命中食物库后由 `FoodLibraryService` 优先按模型 `unit` + `quantity` 匹配食物库家用单位克重（如 `1 个 = 290g`）计算总克重，再用每 100g 营养重算 5 项营养，并保留 `unit` / `quantity`。`resolveStrictItems(items, ocrText: ...)` 融合主菜名、`alternatives` 与 OCR 包装候选：OCR 命中可在模型只给泛称或漏识别时提升到首位绑定；未命中时将三路线索的 Top-K 候选去重合并进 `LibraryMatchPanel` 芯片；非严格模式 `resolveRecognizedItems` 支持 `alternatives` 回退查找。
- 原图持久化与微调数据集导出：拍照保存时 `MealLogRepository.recordPhotoItems` 调用 `PhotoCropService.persistOriginalPhoto` 把 `image_picker` 缓存原图复制/缩放（≤1024px）到 `<ApplicationSupport>/meal_photos/`，避免系统清缓存丢图（菜品缩略图仍在 `dish_photos/`）。「我的 → 备份与恢复 → 导出微调数据集（含照片 ZIP）」调用 `TrainingExportService`（`lib/core/services/training_export_service.dart`），按真实照片路径聚合输出 `qingka-training-export-<timestamp>.zip`（`manifest.json` + `records.jsonl` + `photos/<filename>`，包含 `name`/`food_id`/`food_source`/`grams`/`unit`/`unit_amount`/`unit_grams`/5 项营养/`from_library`），自动跳过已失效路径，无可导出数据时抛 `TrainingExportException` 并在页面提示；通过 `SharePlus` 分享，用于路线 3 用户真实照片 LoRA 训练。
- 识别成功的菜品以 `source = 'ai'` 写入 `foods`，同名时复用已有记录、不覆盖 curated 食物；拍照保存时同时写入 `food_id`，之后可在食物库中直接搜索。
- Key 使用 `flutter_secure_storage` 存储（key 名 `ai.apiKey`），不写入 SQLite、源码、日志或备份文件；UI 掩码显示。
- 没有 Key 且没有本地模型时拍照识别返回演示结果，推荐走本地引擎，每日文案用兜底，不阻塞记录流程。
- 不要创建或提交 `.env` 来存 Key；本项目不通过环境变量注入 AI Key。

### 本地离线模型与识别引擎路由

- 入口：「我的 → AI 功能 → 本地模型」（`/settings/ai/local`），代码在 `lib/core/models/local_model.dart`、`local_model_runtime.dart`、`local_model_store.dart`、`local_model_service.dart` 与 `lib/features/settings/local_model_screen.dart`。
- 识别方式：`AiConfig.engine`（`AiEngine.cloud` / `AiEngine.local`，设置键 `SettingsKeys.aiEngine = 'ai.engine'`）；在「AI 功能 → 识别方式」直接切换并即时保存，不依赖 API Key 是否存在。本地模式下 `isChatReady` 为 false，云端专属功能（推荐、每日文案、目标计划、趋势建议）回退本地规则。
- 路由（`AiService._runRecognition`）：
  - `AiEngine.local`：只走本地模型，不发起任何云端请求；所选档位未就绪时报错提示下载或切回云端。
  - `AiEngine.cloud`：优先云端；未配置 Key、云端配置不完整或云端请求抛 `AiException`（网络、超时、HTTP 错误、解析失败、模型不支持图片等）时，若本地档位已就绪则自动回退本地并标记 `fallbackFromCloud: true`；本地也失败时合并云端与本地错误；无 Key 且无本地模型时保持原有演示结果/错误。
  - 0.8B 极速档与中餐定制档不支持拍照与营养表：云端失败回退到纯文字档时返回合并错误，不会静默产出错误结果。
- 本地结果带 `local: true`，云端失败回退时同时带 `fallbackFromCloud: true`，UI 显示对应提示（回退提示不得声称未向云端发送过内容）。本地模型只接管识别路径（拍照 / 一句话 / 菜名估算 / 包装营养表）。
- 推理使用 `llamadart`（0.37.0）：`.gguf` 走 llama.cpp，`.litertlm` 走 LiteRT-LM 原生运行时；模型从 Hugging Face / `hf-mirror.com` 下载，固定 revision、文件名、大小与 SHA256（见 `LocalModelCatalog`），下载后由 `llamadart` 校验；模型仅存应用私有目录。下载源默认国内镜像 `hf-mirror.com`，可在本地模型页切换为 Hugging Face（设置键 `SettingsKeys.localModelSource = 'ai.local.source'`）；优先源失败时自动尝试另一个源。当前仅 Android arm64-v8a / x86_64 支持，32 位设备在 UI 中说明不支持。`.litertlm` 不发送 `responseFormat`：llamadart 的 LiteRT-LM 原生 JSON Schema 仅对 macOS arm64 CPU 的规范 Qwen3 模板开放，Android 或 qwen3.5 文件名会在生成前抛错；JSON 契约靠提示词与 `AiService` 解析兜底，GGUF 仍使用严格 JSON grammar。
- 加速方式：设置键 `SettingsKeys.localModelAccelerator = 'ai.local.accelerator'`，默认 `LocalModelAccelerator.auto`（GPU 优先）/ `npu`（NPU 优先）/ `cpu`（仅 CPU）；`LocalModelRuntime`（`local_model_runtime.dart`）负责设备选择与回退：
  - `.gguf` + auto：先以 `ComputeDevice.gpu` 加载；Android 依次尝试 `GpuBackend.vulkan` 与 `GpuBackend.opencl`（llamadart 拒绝 Qualcomm/Imagination 专有 Vulkan 驱动，Adreno 需走 OpenCL，Adreno 750 仍被拒），全部失败才改用 `ComputeDevice.cpu` 并标记 `fellBackToCpu`；GPU 生成中途失败或返回空内容时重新以 CPU 加载并重试一次。
  - `.litertlm` + auto：以 `ComputeDevice.auto` 加载（LiteRT-LM 在 Android 优先 GPU，仅在引擎创建阶段自动回退 CPU，`getLoadReport()` 的 `gpuEngineFallback` 调整标记回退；生成中途出错不会自动换 CPU）；实际设备在首次生成后确定，首次生成失败时也会同步报告。`cpu` 下两种格式均固定 `ComputeDevice.cpu`。
  - `.litertlm` + npu（仅 Android）：先以 `ComputeDevice.npu` + `dispatchLibDir`（应用私有目录 `local_models/npu/`）加载，确认实际设备为 NPU 后采用；未就绪、加载失败或实际不是 NPU 时标记 `fellBackFromNpu` 并继续走 GPU 优先路径。生成中途失败或返回空内容时按 NPU → LiteRT-LM auto GPU → CPU 逐级重载并重试（最多 2 次）。GGUF 档位（2B 主力档、视觉微调 2B、0.8B 极速档）没有 llama.cpp NPU 后端，npu 偏好下静默按 GPU → CPU 加载，不标记 `fellBackFromNpu`。
  - 服务把运行时 `activeDevice` / `fellBackToCpu` / `fellBackFromNpu` 同步到 `LocalModelState.loadedDevice` / `fellBackToCpu` / `fellBackFromNpu`（生成失败也同步；重试后运行时已卸载时清空已加载状态），本地模型页显示「当前档位运行在 GPU/CPU/NPU」与回退提示；切换加速方式会持久化并在 `_exclusive` 队列中等待进行中的推理完成后卸载模型，下载中不允许切换。
  - NPU 运行库与一键适配：APK 不内置厂商 dispatch 库。`LocalModelCatalog.npuRuntimeSpecs` 固定官方 LiteRT NPU 运行库（Google Maven `dl.google.com/dl/android/maven2` / 阿里云 Google 镜像的 2.4.1 AAR：Qualcomm、MediaTek、Google Tensor；Qualcomm 另加 Maven Central `com.qualcomm.qti:qnn-runtime:2.52.0`，按 `LocalDeviceInfo.hexagonVersion` 只解压当前 Hexagon 代际 Stub/Skel；Tensor 要求 Android 16 / API 36 且排除 `BP2A*`；Samsung 无公开运行库，自动使用 GPU）。`PlatformBridge` 在 `qingka/platform` 提供 `deviceInfo`（Build.SOC_MANUFACTURER/SOC_MODEL + `getprop ro.board.platform` 等），`LocalModelService.adaptNpu()` 根据芯片匹配 `LocalNpuRuntimeSpec`，通过 `LocalModelStore.downloadNpuRuntime(...)`（`archive` 解压 AAR，校验大小与 AArch64 ELF 头，写入 `local_models/npu/`）下载安装，探测成功后自动切到「NPU 优先」并持久化；进度在 `npuDownloading` / `npuDownloadProgress` / `npuDownloadReceivedBytes` / `npuDownloadTotalBytes`，与模型 / LoRA 下载互斥且可取消。`LocalModelStore` 仍保留 `locateNpuDispatch()` / `saveNpuLibrary(...)` / `removeNpuDispatch()`（`.so`、上限 512 MB、校验 ELF 头；识别 `^libLiteRt.*Dispatch.*\.so$` 与 `^libLiteRt.*CompilerPlugin.*\.so$`）供本地模型页折叠的「进阶 / 手动导入」兜底；`LocalModelService` 用 llamadart 的 `probeLiteRtLmNpuDispatch({dispatchLibDir})` 探测并把结果（`npuAvailable` / `npuVendor` / `npuProbeMessage`）与运行库信息（`npuDispatch`）写入状态，支持 `importNpuLibrary` / `removeNpuLibrary`（下载中拒绝；变更时卸载模型并重新探测）。`AndroidManifest.xml` 声明可选 `libOpenCL.so` 及 Qualcomm / MediaTek / Google Tensor 系统原生库。`pubspec.yaml` 的 `hooks.user_defines.llamadart` 显式选择 `llamadart_native_runtimes`（android/linux/windows-x64/macos-arm64 含 `llama_cpp` + `litert_lm`；windows-arm64/macos-x86_64 仅 `llama_cpp`）与 `llamadart_native_backends`（android-arm64 含 `cpu` + `vulkan` + `opencl`，其余仅 `cpu`）。
- 性能模式：设置键 `SettingsKeys.localModelPerformance = 'ai.local.performance'`，默认 `LocalModelPerformanceMode.balanced`（均衡）/ `performance`（性能优先），避免推理占满设备导致界面卡顿。
  - 均衡：GGUF 线程数 `cores <= 2 ? 1 : min(4, cores ~/ 2)`，批处理线程为线程数一半（至少 1）；通过 `lib/core/utils/gguf_metadata.dart` 的 `readGgufBlockCount` 读取 GGUF 头的 `block_count`，`balancedGpuLayers` 取约 3/4 层（`(blockCount * 3) ~/ 4`，限制在 `[1, blockCount - 1]`）放到 GPU，其余留在 CPU，GPU 失败回退 CPU 时仍用受限线程数；LiteRT-LM 的 CPU 推理同样限制线程数（GPU/NPU 忽略 `numberOfThreads`）。
  - 性能优先：保持旧行为（GGUF 线程 2/4/6，批处理线程等于线程数，`gpuLayers = maxGpuLayers` 全部放 GPU）。
  - `setPerformanceMode` 持久化并在 `_exclusive` 队列中等待推理完成后卸载模型，下载中不允许切换；本地模型页「性能模式」分段控件切换。
- 档位：
  - 2B 主力档 `Qwen3.5-2B-UD-Q4_K_XL` + `mmproj-F16`（约 2.0 GB，GGUF）：拍照识别、包装营养表 OCR、一句话记录（支持多轮草稿）、按菜名估算营养。
  - 视觉微调 2B（`LocalModelTier.vision`，`Qwen3.5-2B` 路线 3 全模态视觉 LoRA——282 个模块（96 视觉塔 + 186 语言层）r=16 微调后合并回基座，导出 `Q4_K_M` 主模型 + 新视觉塔 `mmproj-F16`，约 1.9 GB，GGUF）：拍照识别、包装营养表 OCR、一句话记录（支持多轮）与按菜名估算；`supportsVision = true`、`supportsCustomLora = false`（不应用自定义 LoRA）；公开托管在 `yousa0624/qingka-food-vision-2b-gguf`，固定 revision `1f399f704d8cfc70de1d319bb4b7f205d7995fe9`，文件 `QingKa-Food-Vision-2B-Q4_K_M.gguf`（1,322,982,240 字节，SHA-256 `0c170e6c7db21b837d8d9f6f080cdd9671a510e8358d280e45ef7dd813119690`）与 `QingKa-Food-Vision-2B-mmproj-F16.gguf`（668,227,040 字节，SHA-256 `22aae29be8506899939121faaa7890778079d93c0e59d8897bd6e1f8778d8561`），也见 `LocalModelCatalog.vision`。
  - 0.8B 极速档 `Qwen3.5-0.8B-UD-Q4_K_XL`（约 0.53 GB，GGUF）：仅文字、单个简短食物（会拒绝多轮 / 多食物 / 拍照 / 营养表），保持非思考模式；模型偶发返回多条时由 `AiService.collapseLiteItems` 过滤为与输入匹配的单项，多食物输出仍报 `liteMultiItemMessage`。
  - 中餐定制 2B（Qwen3.5-2B 中餐 LoRA 微调的纯文字档，无视觉投影文件，支持多轮一句话记录与按菜名估算，不支持拍照与营养表 OCR）：见下方「中餐定制 2B 档位」。
- 所有档位均固定 `enableThinking: false`。
- 自定义 LoRA：本地模型页支持导入本机 llama.cpp GGUF LoRA 适配器（`.gguf`，校验 GGUF 文件头，上限 1 GB），仅叠加到「2B 主力档」（`LlamaCppModelParams.loras`，`LoraAdapterConfig.source`），可启用/停用/调整强度（0.1–1.5×，默认 1.0×）；`LocalModelService` 把文件复制到应用私有目录 `local_models/lora/lora_adapter.gguf`，持久化 `SettingsKeys.localModelLoraEnabled = 'ai.local.lora.enabled'` 与 `SettingsKeys.localModelLoraScale = 'ai.local.lora.scale'`；模型已载入且档位支持自定义 LoRA 时，启用/停用/调强度（0.1–1.5×）与移除优先通过 llamadart `LlamaEngine.clearLoras()` + `setLoraSource(...)` 热插拔（`LocalModelRuntime.updateLora`），不卸载基座模型，失败或不支持热插拔时回退卸载/重载；视觉微调 2B、中餐定制档（LiteRT-LM）与 0.8B 档不应用自定义 LoRA。PEFT safetensors 需在工具侧用 `convert_lora_to_gguf.py` 转换，见 `tools/food_lora/README.md`「在 App 中加载自定义 GGUF LoRA」。
- LoRA 一键下载：本地模型页「模型微调（可选）」区提供 `LocalModelCatalog.loraPresets` 预设卡片：推荐首位的「轻卡食物库对齐视觉+文本 LoRA」`LocalModelCatalog.dbAlignedLora`、「轻卡中餐视觉增强 LoRA」`LocalModelCatalog.visionTextLora` 与「轻卡中餐文本 LoRA」`LocalModelCatalog.textLora`，点「下载并启用」后 `LocalModelService.downloadLoraPreset` 通过 `LocalModelStore.downloadLora` 下载、校验后写入同一 LoRA 槽、记录 `presetId` 并自动启用。`dbAlignedLora` 为 `QingKa-Food-DB-Aligned-LoRA-F16.gguf`（33,664,224 字节，SHA-256 `5a60fc0097c7a9a251a9ce0cc76ad9114ecf1a0d9ce4118b36f4bace04281aa2`，`id = qingka-db-aligned-lora-2b`），面向本地食物库菜名对齐训练的视觉+文本混合 LoRA（仅语言层外置），托管在同一仓库固定 revision `65b81bd35458c804f005cc7406404ee43439fd35`；`visionTextLora` 为 `QingKa-Food-Vision-Text-LoRA-F16.gguf`（33,664,224 字节，SHA-256 `8281ca25075ecacb2e944b4ade38f041c666215e20c8496af3239012dd2b86cb`），由 `tools/food_lora/export_vision_text_lora.py` 从视觉微调 LoRA 提取 186 个语言层模块并转换，托管在 `yousa0624/qingka-food-qwen35-2b-lora-gguf`（固定 revision `ca9d7f887c9007261624473cc5a3523b730c81d4`）；`textLora` 从 `yousa0624/qingka-food-qwen35-2b-lora-gguf` 下载 `QingKa-Food-Text-LoRA-F16.gguf`（固定 revision `5fb3a40fb4d9061d0a3cd2c3e37804dd1e8da61a`，33,664,640 字节，SHA-256 `d02dfaeed4f782adabd089a409d5956a269b5645599633bced25f168fa21f6a8`）。LoRA 下载与模型 / NPU 运行库下载互斥（`LocalModelState.isDownloading` 覆盖三者），可取消，下载进度在 `downloadingLoraId` / `loraDownloadProgress` / `loraDownloadReceivedBytes` / `loraDownloadTotalBytes`，下载或导入预设会替换已有适配器（页面确认框会提示）。
- 设置键 `ai.local.tier`、`ai.local.source`、`ai.local.accelerator`、`ai.local.performance`、`ai.local.lora.enabled`、`ai.local.lora.scale`、`ai.strict.foodLibraryMatch`、`ai.cloud.enableSearch` 与 `ai.engine` 均为设备本地状态，不进入备份与同步；备份导入时保留本机已选档位、下载源、加速方式、性能模式、LoRA 设置与识别方式；清空所有数据会删除本地模型文件、NPU 运行库与 LoRA 适配器并重置为默认（2B 档位、国内镜像、GPU 优先、均衡性能模式、云端 API）。
- 严格匹配本地食物库：`AiConfig.effectiveStrictLibraryMatch` 默认本地模型开启（云端默认关，可在「AI 功能 → 严格匹配本地食物库」配置，`SettingsKeys.strictFoodLibraryMatch = 'ai.strict.foodLibraryMatch'`）。开启时通过 `FoodNameMatcher.matchTopK` / `FoodLibraryService.resolveStrictItems` 仅自动绑定 exact/combo/loose 高置信结果并写 `foodId`；其余卡片显示「待确认 · 请匹配食物库」与 Top-K 候选 / 搜索食物库 / 联网搜索营养（`OnlineFoodSearchService`：中国疾控营养标签库 + Open Food Facts）/ 仅本次记录（`logOnly: true`），识别与保存均不静默创建 `source='ai'` 食物。云端联网搜索扩展 `ai.cloud.enableSearch` 仅在显式开启且 DashScope 域名时附加 `enable_search: true`。
- 识别分阶段进度：`RecognitionProgress` / `RecognitionStage`（`lib/core/models/recognition_progress.dart`）经 `LocalModelRuntime` → `LocalModelService` → `AiService` / `DescribeLogService` → 拍照页与一句话页传递；GGUF 走 `LlamaEngine.create` 流式累计 token 数（`enableThinking: false`），拍照在 `preparingImage` 之后发 `scanningText`（「识别包装文字…」）做前置离线 OCR，加载 LoRA 前发 `loadingLora`、云端失败回退本地发 `fallbackToLocal`；UI 统一用 `RecognitionProgressView` 展示步骤清单、耗时与 token 进度。
- 不要手改生成文件或绕过 `AiService` 直接调用 `LocalModelService.complete`；UI 页面通过 `localModelProvider` 读取状态，服务加载与推理在内部串行排队。

### 中餐定制 2B 档位

- 模型：`Qwen3.5-2B`（基座 revision `fffbc0d8711cf87df6d1f97938c5e50ef94aadc7`）经轻卡中餐营养文本 LoRA（r=16, alpha=16，注意力 / MLP / GatedDeltaNet 投影层，训练与数据见 `tools/food_lora/`）微调后，合并为 LiteRT-LM GPU composite `.litertlm` 单文件，公开托管在 `yousa0624/qingka-food-qwen35-2b-litertlm`，固定 revision `04111b0fc4862fdbf46121e88143327a04442a63`，文件名 `QingKa-Food-Qwen3.5-2B-GPU.litertlm`（2,045,526,016 字节，约 2.0 GB，SHA-256 `ad81cbd01cf3912604d17dd6b5aca2a363e8a6304804c9e08eb6f0dfe58c20be`）；也见 `lib/core/models/local_model.dart` 的 `LocalModelCatalog.custom`。旧 GGUF 版本保留在 `yousa0624/qingka-food-qwen35-2b-gguf`。
- 来源配方：社区 `john-rocky/hf-to-litertlm` 的 Qwen3.5 GPU composite（`litert-torch` @ `65aafa499fb696587c7e9abfc9ee15c5a87eda84`，`litert_lm_builder.py` @ `fe5c2bd87e53b0c99b1dfef9a55ca68b7022a096`；通道级对称 int8 量化、`in_proj_a` / `in_proj_b` 保留浮点、4K 上下文、fp32 激活、externalized weights、`conv_state` channels-last）。转换步骤与踩坑（低内存导出+独立量化、`--tflite-sha256-item`、LF 换行、`section_checks` 路径、`unpack` 输出目录、`responseFormat` 限制）见 `tools/food_lora/README.md`「LiteRT-LM GPU 包（`.litertlm`）导出与发布」。
- 纯文字档：支持多轮一句话记录与菜名估算，`supportsVision = false`，无视觉投影器，不支持拍照识别与营养表 OCR；所有请求 `enableThinking: false`，`.litertlm` 请求不发送 `responseFormat`（见上）。
- 运行时：`llamadart` 0.37.0 的 LiteRT-LM 原生路径（`.litertlm` 后缀自动选择；llamadart 打包的 `litert-lm-native` 为 `v0.21.0-3`，已用 `litert-lm` 0.21.0 Python Engine 在 Colab 冒烟通过；**0.19.x 运行时太旧，会在 12.7 GB CPU 机器上加载 OOM**），Android arm64-v8a / x86_64 可用。GPU 加速用 LiteRT-LM `ComputeDevice.auto` / GPU 委托，仅引擎创建失败时自动回退 CPU，生成中途失败不会自动切 CPU（可手动切「仅 CPU」）；NPU 可在本地模型页「一键适配 NPU」自动下载对应 SoC 的官方运行库（APK 未内置，详见上文），仅本档的 `.litertlm` 目前会走 NPU。

## 已知技术债（不要当成新代码范本）

- 颜色/字号/间距/圆角已统一走 `AppColors` / `AppFontSizes` / `AppSpacing` / `AppRadii`；组件自身的显式尺寸（如卡片宽高）仍保留字面量。
- `home_screen.dart`、`photo_flow_screen.dart`、`onboarding_screen.dart`、`trends_screen.dart` 等文件较大，UI 与持久化耦合。
- 主要写入路径已收敛到 `lib/core/repositories/`；部分页面仍直接读取 `AppDatabase` 或依赖 Drift 生成行类型，后续继续按读模型拆分。
- 设置二级页已统一使用 `AppDetailScaffold` + Bento 组件；`add_food_screen.dart` 等长列表用 `SliverList` 懒加载，但搜索与分类过滤仍留在页面内。
- 备份恢复已通过 `AppDatabase.replaceAllData()` 单事务执行；新增数据结构优先写入 Drift 迁移，历史语义修复集中在 `AppStartupService` 与 seed 版本流程，避免继续把迁移逻辑散落到 Provider。
- 生产路径的时间戳与“今天/餐次”判断应通过 `clockProvider` 或可注入 clock 传递；纯工具函数可保留 `now ?? DateTime.now()` 作为调用方省略参数时的默认值。
- 本地无 `android/key.properties` 时 release 构建仍回退 debug 签名；CI 只发布 release 签名的包。
- 健康通知解析依赖华为运动健康等 App 的通知文案关键词（正则），版本更新可能需要调整；原生监听服务只处理 `NotificationHealthStore.allowedPackages` 白名单，Dart 侧解析在 `notification_health_service.dart`。

## 参考

- [CONTRIBUTING.md](CONTRIBUTING.md)：分支、提交、门禁、测试、安全、PR 准则
- [README.md](README.md)：运行、构建、AI Key 配置、目录说明
- [scope.md](scope.md)：v1 产品范围与已定决策
