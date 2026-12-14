# 工程维护准则

本文记录轻卡项目的协作与维护规则。所有改动（包括 AI 辅助开发）都应遵守。产品范围见 [scope.md](scope.md)，代码结构与 AI 约定见 [CLAUDE.md](CLAUDE.md)。

## 1. 分支与提交

- 维护性改动从 `main` 新建分支，例如 `chore/maintainability`；不要在默认分支直接开发。
- 一个阶段一个提交，提交信息清晰，使用前缀：
  - `docs:` 文档
  - `chore:` 工程/仓库维护
  - `chore(lint):` 静态检查规则
  - `style:` 纯格式化
  - `ci:` CI 配置
- `dart format .` 必须单独一个提交，避免格式化噪音混入逻辑改动。
- 不在提交中夹带无关重构、未使用依赖删除或业务行为变更。

## 2. 改动范围纪律

- **不改界面和业务行为**：维护性优化不得改变 UI 呈现、交互流程、数据模型或计算口径，除非需求明确要求。
- 发现 bug（包括未修改的存量问题）时直接自动修复并验证，不再只记录到阶段报告；性能、耦合或过期依赖等较大改动可先说明方案再处理。
- 不擅自改写 Git 历史、不删除用户数据、不提交生成物或本机配置。

## 3. 主题与设计规范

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

## 4. 安全与密钥

- 不得提交任何 API Key、Token、密码、签名文件或 `.env`。
- AI API Key 只通过 App 内「我的 → AI 识别」写入 Android 安全存储，不写入源码、SQLite 或备份。
- `.gitignore` 必须覆盖 `build/`、`.dart_tool/`、`android/build/`、`android/.kotlin/`、`android/local.properties`、`key.properties`、`*.jks`、`*.keystore`、`.env*`。
- 如发现历史中曾有密钥：立即报告，不自行改写历史；按团队流程轮换密钥并清理。

## 5. CI 与依赖

- CI 目标（阶段四落地）：PR 构建 debug APK 并上传 artifact。
- Flutter 版本固定，保证本地与 CI 一致；当前为 `3.47.9`。
- Dependabot 每周检查 `pub` 和 `github-actions` 依赖。
- 不保留未使用的直接依赖；删除依赖前先确认运行时/Manifest/插件传递依赖，不直接批量删除。
- 过期依赖只记录，升级需单独评估和验证。

## 6. PR 检查清单

提交 PR 前确认：

- [ ] 未提交密钥、本机配置、构建产物
- [ ] 模拟器/真机验证关键路径（如涉及 UI）
- [ ] PR 描述包含改动说明、截图（如适用）和未处理问题

PR 模板位于 `.github/pull_request_template.md`（阶段五加入）。
