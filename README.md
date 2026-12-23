<p align="center">
  <img src="./assets/branding/xmgo.png" width="112" height="112" alt="XMGO 应用图标">
</p>

<h1 align="center">XMGO</h1>

<p align="center">XMGO ios 第三方喜马拉雅免费听书 app，跳过广告过程，直接听书</p>

<p align="center">
  <a href="./CHANGELOG.md">v0.1.2</a> · <code>iOS 15.0+</code> · <a href="./LICENSE">AGPL-3.0-or-later</a>
</p>

<p align="center">
  <strong><a href="https://github.com/juzinailao/XMGO/releases/latest/download/XMGO.ipa">下载最新版 IPA</a></strong>
  · <a href="https://github.com/juzinailao/XMGO/releases">历史版本下载</a>
  · <a href="./CHANGELOG.md">更新日志</a>
</p>

XMGO 是一个基于 Flutter 的独立 iOS 音频客户端，沿用了 <a href="https://github.com/teikengstudio/XMPlus">XMPlus</a>部分音频业务。

## 界面预览

<p align="center">
  <img src="./docs/screenshots/home-light.jpg" width="47%" alt="XMGO 首页浅色模式">
  <img src="./docs/screenshots/home-dark.jpg" width="47%" alt="XMGO 首页深色模式">
</p>

## 功能

- 浏览推荐、榜单和分类，也可以搜索专辑、声音和主播。
- 在书架管理收藏、收听历史和下载，从上次听到的位置继续收听。
- 播放器支持播放队列、倍速和定时关闭。
- 轻点首页头像打开侧栏，管理账号、听时和偏好。
- 外观可选浅色、深色或跟随系统。iOS 26 支持原生 Liquid Glass，较早系统使用兼容材质。

## 安装

在发布页下载 `XMGO.ipa`，并用同页的 `XMGO.ipa.sha256` 校验文件。IPA 需要使用你自己的签名安装。覆盖安装及资料保留取决于安装工具使用的应用标识、签名和授权配置。

## 构建

需要 macOS、Xcode 26（含 iOS SDK）、Flutter 3.47.9、Dart 3.13.7 和 CocoaPods 1.16.2。App 的最低系统版本为 iOS 15.0。

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
bash tool/build_ipa.sh
tool/audit_ipa.sh
```

构建生成 `dist/XMGO.ipa` 和对应的 SHA-256 文件。每次构建还会单独归档到 `dist/v版本号/Build-构建号/`。重复构建同一版本时会自动创建带后缀的新目录。

## 许可证与资源

XMGO 源码按 GNU Affero General Public License v3.0 或之后版本发布。第三方内容保留各自的许可证与版权声明。[许可证](LICENSE) · [原始声明](NOTICE) · [第三方说明](licenses/XMGO-NOTICES.md)

界面字体采用 HarmonyOS Sans SC。应用内可在侧栏的「关于 → 开源许可证」查看字体和其他许可证。首页灯塔图为 XMGO 项目通过图像生成工具制作的美术资源。

## 维护

检查命令、提交钩子和验证流程见 [维护说明](MAINTAINING.md)。
