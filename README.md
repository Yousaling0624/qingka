<div align="center">

# 🥗 轻卡 QingKa

**本地优先的 Android 饮食记录与减重助手**

记录每一口，算清每一天 —— 热量、宏量、缺口、断食、趋势，全都在你的手机里。

[![Flutter](https://img.shields.io/badge/Flutter-3.47.9-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.13.7-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](#)
[![minSdk](https://img.shields.io/badge/minSdk-28-blue)](#)
[![Release](https://img.shields.io/github/v/release/Yousaling0624/qingka?label=release&color=5B8DEF)](https://github.com/Yousaling0624/qingka/releases)
[![Last Commit](https://img.shields.io/github/last-commit/Yousaling0624/qingka?color=5B8DEF)](https://github.com/Yousaling0624/qingka/commits/main)
[![Actions](https://img.shields.io/github/actions/workflow/status/Yousaling0624/qingka/build-apk.yml?label=CI)](https://github.com/Yousaling0624/qingka/actions)

</div>

---

## ✨ 为什么是轻卡？

- 🔒 **本地优先** — 所有记录存在本机 SQLite，默认不上传任何服务器；AI Key 存系统安全存储，不写入备份。
- 🎯 **吃得明白** — 四环热量/宏量进度、还可吃热量、每日缺口一目了然。
- 📷 **拍照即记** — 拍一张照片，AI 识别菜品、估算营养、自动裁切缩略图，结果可改可调。
- 🤖 **AI 可选** — 支持 DeepSeek / OpenAI / 任意 OpenAI 兼容端点；也可下载本地 Qwen3.5 模型（2B 主力档 / 0.8B 极速档）离线识别；不配 Key 也能完整使用，自动回退本地规则。
- 🩺 **接上真实数据** — Health Connect + 健康 App 通知读取，自动拿到步数、活动热量与基础代谢。
- 🎨 **好看且克制** — 中性大圆角 Bento 风格、深浅双主题、液态玻璃底栏、Manrope 数字字体。

## 📱 功能一览

| 模块 | 能做什么 |
| --- | --- |
| 🏠 **首页** | 热量与三大营养素四环、断食与体重卡片、今日记录、7 天缺口迷你柱、下一餐翻页卡 |
| 🍱 **记录** | 6900+ 条内置食物库（含 170+ 连锁餐饮/茶饮/便利店/包装品牌），中文/拼音搜索，克数或家常单位，自定义食物，按菜名查库或让 AI 估算 |
| 📸 **拍照识别** | 相册/相机 → 视觉模型 → 可修改菜名/份量/营养 → 记入餐次并沉淀到「我的食物」 |
| 💬 **一句话记录** | 说说「中午吃了两碗米饭和番茄炒蛋」，AI 拆成食物、份量和餐次；营养优先取本地食物库，可继续对话修改，确认后记入 |
| 🍽️ **下一餐推荐** | AI 从本地食物库选 3 组方案并按本地营养数据重算；离线自动回退规则引擎，一键记入 |
| 💬 **每日文案** | 首页问候 + 当日小提示，按天缓存，失败自动兜底 |
| ⏳ **轻断食** | 固定 16:8 进食窗口（8 小时），可选吃三餐或吃两餐方案，倒计时与进度 |
| 📈 **趋势** | 7 / 14 / 30 天缺口柱状图、体重折线、目标日期预计、趋势建议（AI + 安全校验） |
| 💪 **健康数据** | Health Connect 优先（步数/活动热量/基础代谢），支持华为运动健康等通知读取，演示模式兜底 |
| ⏰ **提醒** | 本地通知提醒记录与生活节律，按设备时区调度 |
| 🧩 **桌面小组件** | 主屏查看今日还可吃热量、已摄入/预算与三大营养素 |
| 💾 **备份恢复** | 一键导出 JSON（不含 API Key）、从备份恢复，换机不丢营养记录 |

## 🚀 快速开始

### 直接安装

前往 [Releases](https://github.com/Yousaling0624/qingka/releases) 下载 `latest` 中对应架构的 APK（`arm64-v8a` / `armeabi-v7a` / `x86_64`），安装即可。

### 从源码运行

> 需要 Flutter 3.47.9、Dart 3.13.7、JDK 25、Android SDK 37。

```bash
git clone https://github.com/Yousaling0624/qingka.git
cd qingka
flutter pub get
flutter run -d emulator-5554
```

打包调试 APK：

```bash
flutter build apk --debug
```

### 开发与测试

```bash
flutter pub get
dart format .          # 或 dart format --set-exit-if-changed .
flutter analyze
flutter test           # flutter test --coverage 查看覆盖率
```

修改数据表后重新生成 Drift 代码：

```bash
dart run build_runner build --delete-conflicting-outputs
```

## 🔑 AI 功能配置

AI 只使用 OpenAI 兼容接口（`GET /models`、`POST /chat/completions`），用于拍照识别、一句话记录、下一餐推荐、每日文案、每日目标计划与趋势建议。

1. 打开 App → **我的 → AI 功能**
2. 选择预设：**DeepSeek**（默认 `https://api.deepseek.com/v1` + `deepseek-chat`）、**OpenAI** 或**自定义**
3. 填入 Base URL 和 API Key（裸域名或带 `/v1` 都行，保存时自动规范）
4. 点「拉取模型」选择模型，或手动填写
5. 点「测试连接」通过后保存
6. 在「识别方式」直接切换**云端 API** / **本地模型**（切换即时生效，无需保存表单）

> 💡 API Key 经 `flutter_secure_storage` 存入 Android 安全存储，不进入源码、SQLite、日志或备份 JSON。项目不使用 `.env` 注入 Key。
>
> 📴 **本地模型与自动回退**：可在「我的 → AI 功能 → 本地模型」下载本地模型（arm64 / x86_64 设备支持）：
> - **2B 主力档**（Qwen3.5-2B，约 2.0 GB）：拍照识别、包装营养表 OCR、一句话记录与菜品估算。
> - **视觉微调 2B**（路线 3 全模态视觉 LoRA：282 个模块覆盖视觉塔与语言层，配新视觉塔 mmproj，约 1.9 GB）：拍照识别、包装营养表 OCR、一句话记录与菜品估算，中餐照片识别更准。
> - **0.8B 极速档**（Qwen3.5-0.8B，约 0.53 GB，非思考模式）：仅文字，适合简洁的单个食物短句识别。
> - **中餐定制 2B**（Qwen3.5-2B · 轻卡微调，约 2.0 GB，LiteRT-LM `.litertlm`）：中餐语料微调，纯文字，支持多轮一句话记录与菜名估算。
>
> ⚡ **GPU / NPU 加速**：默认「GPU 优先」——GGUF 档位在 Android 先试 llama.cpp Vulkan，被拒时再试 OpenCL（覆盖 Adreno 等 Qualcomm 专有 Vulkan 驱动机型；Adreno 750 仍不可用），GPU 加载失败或 GPU 生成失败 / 返回空内容时自动改用 CPU 重试一次，中餐定制档走 LiteRT-LM GPU 委托（引擎创建失败时自动回退 CPU），并在本地模型页标明当前实际设备与是否已回退；可在本地模型页切换「NPU 优先」或「仅 CPU」。LiteRT-LM 的 CPU 回退只发生在加载阶段，生成中途出错不会自动换 CPU，可手动切「仅 CPU」重试。
>
> 🧠 **NPU 推理**：APK 不内置厂商 NPU 运行库。本地模型页「高级设置 → NPU 加速」会自动识别手机芯片：高通骁龙、联发科天玑、Google Tensor 提供「一键适配 NPU」，自动下载并校验官方 LiteRT NPU 运行库（高通另含 QNN 运行时，只解压当前 Hexagon 代际），安装后自动切换「NPU 优先」；三星或暂不支持的机型会直接使用 GPU 加速，无需额外配置。仅「中餐定制 2B」（`.litertlm`，Android arm64）目前会走 NPU；「NPU 优先」下若加载或生成失败会按 NPU → GPU → CPU 依次回退并在页面标明，GGUF 档位（含「视觉微调 2B」）会静默使用最佳 GPU / CPU 路径。仍可在「进阶 / 手动导入」中手动导入厂商 `.so` 作为兜底。
>
> 🎨 **中餐增强 LoRA**：已下载「2B 主力档」的用户可在「模型微调（可选）」中一键下载约 33 MB 的「轻卡食物库对齐视觉+文本 LoRA」（推荐首位，对齐本地食物库菜名）、「轻卡中餐视觉增强 LoRA」（从路线 3 全模态视觉微调 LoRA 提取语言层）或「轻卡中餐文本 LoRA」，无需重新下载 2B 模型即可提升中餐识别与文字记录效果。
>
> 🍃 **均衡性能模式**：默认「均衡」，给界面留出余量——GGUF 档位最多用一半 CPU 核心（不超过 4 个）、批处理线程再减半，并把约四分之三的层放到 GPU、其余留在 CPU；LiteRT-LM 的 CPU 推理同样限制线程数。推理略慢，但刷页面、输入时卡顿和发热明显减少；需要最快速度时可在本地模型页切到「性能优先」。
>
> 选择「本地模型」后识别只在本机运行、不会请求云端；选择「云端 API」时，未配置 Key 或云端请求失败（网络、超时、HTTP 错误、返回无法解析等）会自动回退到已下载的本地模型，并在结果中明确提示已回退。推荐、每日文案、目标计划与趋势仍使用云端或本地规则引擎。
>
> 模型下载源默认使用国内镜像 `hf-mirror.com`，可在「本地模型」页随时切换为 Hugging Face；任一源不可用时自动尝试另一个源。模型文件只保存在应用私有目录，不进入备份与同步；清空数据会一并删除。未下载本地模型时，拍照走演示结果、推荐走本地引擎、文案与目标用确定性兜底，记录流程照常可用。

## 🩺 健康数据

- **Health Connect**（优先）：步数、活动热量、基础代谢。首次授权会申请 `READ_BASAL_METABOLIC_RATE`，取最近 7 天最新有效记录（500–5000 kcal/天）；缺失时回退 Mifflin-St Jeor 公式。
- **健康通知**（华为运动健康等）：通过 Android `NotificationListenerService` 读取白名单健康 App 的通知，提取今日步数与活动热量。通知原文只存应用私有存储并按天清理。
- **数据优先级**：Health Connect → 健康通知 → 最近 7 天均值 / 活动量估算。
- 基础代谢只用于计算 TDEE，不是摄入下限；唯一硬下限为 1200（女）/ 1500（男）kcal。

- **演示模式**：首次安装未授权健康数据时使用演示数据，可在「我的 → 健康数据」关闭。

## 🎨 设计语言

- 颜色、字号、间距、圆角全部来自 `lib/core/theme/app_tokens.dart`，浅色背景 `#F0F1F3` / 卡片 `#FFFFFF`，深色背景 `#0B0B0C` / 卡片 `#1C1C1E`
- 强调色默认雾蓝 `#5B8DEF`，支持珊瑚、琥珀、水青、紫藤、松绿与自定义
- 卡片 24dp 圆角、页面边距 16dp、卡间距 12dp、内边距 20dp；无边框无阴影
- 液态玻璃底栏（`liquid_glass_renderer`）+ 顶栏渐进式模糊（`soft_edge_blur`），可在设置中关闭
- 数字使用随包分发的 Manrope 400–700（SIL OFL），启用 tabular figures 防止跳动
- 动效遵守系统「移除动画」设置

## 🛠 技术栈

| 领域 | 选型 |
| --- | --- |
| 框架 | Flutter 3.47.9 / Dart 3.13.7 |
| 状态管理 | Riverpod 3 |
| 数据库 | Drift + SQLite |
| 路由 | go_router |
| 图表 | fl_chart |
| 健康数据 | Health Connect (`health`) |
| 安全存储 | `flutter_secure_storage` |
| 本地通知 | `flutter_local_notifications` + `timezone` |
| 网络 | Dio（OpenAI 兼容接口） |
| 构建 | GitHub Actions（Flutter 3.47.9 + JDK 25） |

## 📂 项目结构

```text
lib/
├── main.dart / app.dart       # 入口、主题与路由装配
├── core/
│   ├── db/                    # Drift 表定义、AppDatabase 与生成代码
│   ├── data/                  # 食物分类等稳定业务常量
│   ├── models/                # 领域模型、设置 Key、断食/提醒/AI/趋势建议模型
│   ├── repositories/          # 页面写入边界与应用服务
│   ├── services/              # AI、食物库、推荐、文案、趋势建议、备份、健康、通知、提醒、小组件
│   ├── theme/                 # AppTokens、AppTheme、AppMotion、玻璃组件
│   ├── utils/                 # 营养计算、日期与格式化
│   ├── widgets/               # 公共 UI 组件
│   ├── providers.dart         # Riverpod Provider 集中注册
│   └── router.dart            # go_router 路由表
└── features/
    ├── home/                  # 首页与推荐
    ├── log/                   # 记录、食物管理、拍照识别、一句话记录
    ├── onboarding/            # 首次使用引导
    ├── settings/              # 资料、目标、AI、健康、断食、提醒、备份
    ├── shell/                 # 启动与底部导航壳
    └── trends/                # 趋势与体重
test/                          # 与 lib 对应的单元测试和 widget 测试
docs/GITHUB_ACTIONS.md         # APK 构建、签名 Secrets 与发布说明
```

## 🗺 路线图

- [x] 手动记录 / 拍照记录 / 下一餐推荐 / 每日文案
- [x] 轻断食、趋势、体重、提醒、桌面小组件
- [x] Health Connect 与健康通知读取
- [x] 条码扫描与本地缓存、WebDAV 多设备同步
- [ ] 食谱导入、5:2 断食

## 🤝 参与贡献

欢迎提 Issue 和 PR！提交前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)，并确保质量门禁全部通过：

```bash
dart format --set-exit-if-changed .
flutter analyze
flutter test
```

更多文档：[CLAUDE.md](CLAUDE.md) · [scope.md](scope.md) · [docs/GITHUB_ACTIONS.md](docs/GITHUB_ACTIONS.md)

## 📄 数据来源与声明

- 内置食物库共 **6907** 条（另含 148 条整餐套餐）：187 条基础食材来自《中国食物成分表（第6版）》（经 [Sanotsu/china-food-composition-data](https://github.com/Sanotsu/china-food-composition-data) 整理），357 条为自建菜品与家常份量估算，907 条为连锁品牌公开营养数据（官网营养计算器/营养表），5456 条为连锁品牌菜品按常见配方与份量估算，覆盖麦当劳、肯德基、汉堡王、必胜客、达美乐、赛百味、星巴克、瑞幸、蜜雪冰城、喜茶、奈雪、海底捞、太二酸菜鱼、萨莉亚、吉野家、711、罗森、全家、山姆、Costco 等 170+ 品牌。应用内会标注每条食物的营养来源（成分表 / 精选 / 连锁 / 份量估算 / AI 估算 / 自定义 / 条码）。
- 菜品、套餐与实际营养会随食材、做法和份量变化，识别与估算结果请人工确认。
- 本项目仅用于个人学习与本地饮食记录，**不构成医学或营养建议**。
- 连锁品牌营养数据整理自各品牌官网、营养计算器或公开营养表，品牌与菜品名称归各自权利人所有；外部食物数据源未声明开源许可证，如需商业分发请自行取得授权。

<div align="center">

**如果轻卡对你有帮助，点个 ⭐ Star 支持一下！**

</div>
