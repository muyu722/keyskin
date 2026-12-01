@AGENTS.md


## iOS 开发与验证环境

- 开发者只有 Windows 电脑和 iPhone，没有 Mac，不能在本地使用 Xcode 或 iOS 模拟器。
- iOS 沿用 `.github/workflows/ios-unsigned.yml`：GitHub Actions 的 macOS 云端编译未签名 IPA；不要另建或随意替换构建流程。
- 开发者下载 IPA 后自行签名、安装到 iPhone 真机验收，并反馈问题。
- 本地优先运行 Windows 可用的 TypeScript 检查、定向单测、专项浏览器 E2E 和 UI 检查。模拟桥接或浏览器测试通过，不代表 Swift 编译或 iOS 真机验收通过。
- 提交、推送、触发 GitHub Actions 构建前必须征求开发者确认；不得自动执行。
- 分阶段改动并集中验证，减少无意义重复构建，但不能为减少构建次数而合并过多高风险修改。
- 修改前检查 Git 状态，保留已有未提交代码和补丁文件。iOS 原生层按 DESIGN.md 的 iOS 专节执行，其他平台继续遵守共用设计规范。
