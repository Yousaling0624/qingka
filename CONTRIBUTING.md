# 工程维护准则

本文记录轻卡项目的协作与维护规则。所有改动（包括 AI 辅助开发）都应遵守。产品范围见 [scope.md](scope.md)，代码结构与 AI 约定见 [CLAUDE.md](CLAUDE.md)。

## 1. 分支与提交

- 开发时建议从最新 `main` 新建功能 / 维护分支，例如 `chore/maintainability`，不要在本地 `main` 堆叠未验证改动。
- 任务完成并通过第 2 节门禁后，默认自动提交并推送 `main` 触发 GitHub Actions，无需再次征求确认；若在独立分支开发，同时推送当前分支。不得 force push 或改写远端历史。
- 一个阶段一个提交，提交信息清晰，使用前缀：
  - `docs:` 文档
  - `chore:` 工程/仓库维护
  - `chore(lint):` 静态检查规则
  - `style:` 纯格式化
  - `test:` 测试
  - `ci:` CI 配置
- `dart format .` 必须单独一个提交，避免格式化噪音混入逻辑改动。
- 不在提交中夹带无关重构、未使用依赖删除或业务行为变更。

## 2. 阶段门禁

每个阶段结束必须运行：

```bash
flutter pub get
flutter analyze
flutter test
```

全部通过后才能提交。涉及格式化的阶段额外运行：

```bash
dart format .
```

约定：

- 质量门禁通过后直接执行自动提交与推送，不再等待用户确认推送。
- `flutter analyze` 必须 0 issue；如果暂时无法清零，必须先报告并在 CI 中使用明确的降级策略，不得静默忽略。
- `flutter test` 必须全部通过；新增核心逻辑必须附带测试。
- 本地 Windows/WSL 调用方式见 [CLAUDE.md](CLAUDE.md) 的「常用命令」。

## 3. 改动范围纪律

- **不改界面和业务行为**：维护性优化不得改变 UI 呈现、交互流程、数据模型或计算口径，除非需求明确要求。
- 发现 bug（包括未修改的存量问题）时直接自动修复并补充测试或验证，不再只记录到阶段报告；性能、耦合或过期依赖等较大改动可先说明方案再处理。
- 需要拆分逻辑以便测试时，先提出最小方案并等待确认；不要借测试名义大改架构。
- 不擅自改写 Git 历史、不删除用户数据、不提交生成物或本机配置。

## 4. 主题与设计规范

- 颜色、字号、间距、圆角必须来自主题 token 或公共组件：
  - 颜色/字号/间距/圆角：`context.tokens`（`AppTokens`，见 `lib/core/theme/app_tokens.dart`）
  - 主题与输入框/按钮样式：`AppTheme`
  - 动效时长与曲线：`AppMotion`
  - Bento 卡片与通用控件：`lib/core/widgets/bento.dart`
  - 浮动底栏与实色弹层：`lib/core/theme/glass.dart`
  - 根页面框架：`lib/core/widgets/app_page_scaffold.dart`；二级页框架：`lib/core/widgets/app_detail_scaffold.dart`；旧页面仍可用 `pagePaddingFor`
- 新增代码禁止硬编码 `Color(0x...)`、魔法字号和魔法圆角。
- 存量页面仍有字面量，属于已知债务；只在改到的范围内逐步收敛，不做无关全量替换。
- 浅色与深色主题都必须可用，跟随系统为默认；强调色通过 `AccentPalette` 派生，页面不得直接写死强调色。
- 只有浮动底栏使用背景模糊，卡片与弹层保持实色。

## 5. 测试准则

- 测试目录与 `lib/` 对应，例如：
  - `test/core/utils/`：纯计算、日期边界
  - `test/core/models/`：断食窗口、模型序列化
  - `test/core/services/`：推荐、备份 JSON
  - `test/features/`：关键页面 widget 测试
- 纯逻辑优先单测；不要为了测试把 UI 逻辑复制一份。
- Widget 测试使用 `ProviderScope` overrides 注入假数据，不连接真实数据库、Health Connect、相机或系统安全存储。
- 与 DB 强耦合的逻辑先提出最小可测拆分方案（如纯 JSON codec、可注入 QueryExecutor），确认后再改。
- 必测边界包括：跨零点/跨月、断食窗口边界、热量安全下限、宏量分配、备份版本与非法 JSON。

## 6. 安全与密钥

- 不得提交任何 API Key、Token、密码、签名文件或 `.env`。
- AI API Key 只通过 App 内「我的 → AI 识别」写入 Android 安全存储，不写入源码、SQLite 或备份。
- `.gitignore` 必须覆盖 `build/`、`.dart_tool/`、`android/build/`、`android/.kotlin/`、`android/local.properties`、`key.properties`、`*.jks`、`*.keystore`、`.env*`。
- 如发现历史中曾有密钥：立即报告，不自行改写历史；按团队流程轮换密钥并清理。

## 7. CI 与依赖

- 当前 CI 在每次 push（含 `main`）和 PR 时运行格式检查、`flutter analyze`、`flutter test --coverage`，随后构建 release APK；PR 额外构建 debug APK；`main` / `v*` 在 release 签名可用时发布或更新 Release。
- 默认交付流程：任务完成并通过门禁后，自动提交并 push 到 `main` 触发 CI；推送后直接向用户汇报提交与已触发 CI，不监听、等待或轮询构建 / Release 结果。
- Flutter 版本固定，保证本地与 CI 一致；当前为 `3.47.9`。
- Dependabot 每周检查 `pub` 和 `github-actions` 依赖。
- 不保留未使用的直接依赖；删除依赖前先确认运行时/Manifest/插件传递依赖，不直接批量删除。
- 过期依赖只记录，升级需单独评估和验证。

## 8. PR 自测清单

提交 PR 前确认：

- [ ] `flutter pub get` 成功
- [ ] `dart format --set-exit-if-changed .` 通过
- [ ] `flutter analyze` 无 issue
- [ ] `flutter test` 全部通过
- [ ] 新增/修改的核心逻辑有测试
- [ ] 未提交密钥、本机配置、构建产物
- [ ] 模拟器/真机验证关键路径（如涉及 UI）
- [ ] PR 描述包含改动说明、截图（如适用）和未处理问题

PR 模板位于 `.github/pull_request_template.md`（阶段五加入）。
