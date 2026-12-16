# AGENTS.md

本仓库的完整工程约定见 [CLAUDE.md](CLAUDE.md) 与 [CONTRIBUTING.md](CONTRIBUTING.md)，在本仓库工作的 AI / 开发者都必须遵守。

## 交付规则

- 每次任务完成并满足对应验证 / 质量门禁后，默认自动提交并 `git push` 到 `origin/main` 触发 GitHub Actions，无需再次征求用户确认。
- 如当前在独立分支开发，同时推送当前分支，确保提交已进入 `main`。
- 推送前先同步 `origin/main`，不得 force push 或改写远端历史。
- 触发 CI 后直接回复用户并说明已推送；不要监听、等待或轮询构建或 Release 结果。
