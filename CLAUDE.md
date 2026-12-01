@AGENTS.md


## iOS 开发与验证环境

- 开发者只有 Windows 电脑和 iPhone，没有 Mac，不能在本地使用 Xcode 或 iOS 模拟器。
- iOS 沿用 `.github/workflows/ios-unsigned.yml`：GitHub Actions 的 macOS 云端编译未签名 IPA；不要另建或随意替换构建流程。
- 开发者下载 IPA 后自行签名、安装到 iPhone 真机验收，并反馈问题。
- 本地优先运行 Windows 可用的 TypeScript 检查、定向单测、专项浏览器 E2E 和 UI 检查。模拟桥接或浏览器测试通过，不代表 Swift 编译或 iOS 真机验收通过。
- 开发者已长期授权在当前开发分支完成检查后自动提交、推送，并使用 `gh` 触发 `.github/workflows/ios-unsigned.yml`；每次必须确认工作流对应正确的分支和提交。
- 自动监控构建、读取失败日志并做必要修复，同一轮最多自动构建三次；三次仍失败时停止并报告。构建成功后提供对应版本和 IPA artifact 下载链接。
- 不得合并到 `main`，不得通过修改工作流触发条件绕过授权边界，也不得执行与 iOS 构建无关的 GitHub 仓库管理操作。
- 分阶段改动并集中验证，减少无意义重复构建，但不能为减少构建次数而合并过多高风险修改。
- 修改前检查 Git 状态，保留已有未提交代码。根目录的 `KeySkin-iOS-Glass-Panels-from-9aae366-9864fa9.patch`、`KeySkin-iOS-Liquid-Glass-f490abd.patch`、`KeySkin-iOS-Liquid-Glass-toolbars-from-98969a2-ce8f654.patch`、`KeySkin-iOS-Native-Popovers-from-9190ed1-02f0623.patch` 永远不得暂存、提交或删除。iOS 原生层按 DESIGN.md 的 iOS 专节执行，其他平台继续遵守共用设计规范。
