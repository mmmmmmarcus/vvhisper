<p align="center">
  <img src=".github/assets/vvhisper.png" width="88" height="88" alt="">
</p>

<h1 align="center">vvhisper</h1>

<p align="center">
  适用于 iPhone、iPad 和 Android 的中英文键盘。<br>
  中英文打字都能离线使用。长按字母键，就能在当前输入框里说话转文字。
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

## 试一试

切到中文，输入 `nihao`，按**空格键**打出「你好」。想接着说，就长按任意字母键，说完松手。打字和语音输入可以在同一个输入框里交替使用。

| 全键盘操作 | 手势 |
| --- | --- |
| 切换英文和拼音 | 轻点语言键。 |
| 移动光标 | 长按空格键并拖动。 |
| 英语与简体中文互译 | 说话时向上滑到候选栏左侧，在翻译图标上松手。 |
| 取消语音输入 | 向上滑到候选栏右侧，在 **×** 上松手。 |

如果想保留原话，松手前滑回字母区即可。

## 离线打字

英文单词建议、自动纠错和中文拼音都可以离线使用。英文自动纠错后，立即按退格键就能撤销这次修改。

在 **Typing Settings（打字设置）** 中可以调整拼音候选词的排序方式。

- **Learn My Words（学习用词）** 默认开启。逐字选出一个人名后，下次再输入相同的拼音，键盘就能把整个名字列为候选词。学习记录只保存在本机，可通过 **Clear Learned Words** 清除。
- **Fuzzy Pinyin（模糊拼音）** 默认关闭。开启后，`z/zh`、`n/l`、`in/ing` 等相近读音可以互相匹配。
- **Sentence Prediction（整句预测）** 默认开启。键盘使用本机的万象语言模型，结合整句语境对候选词排序。关闭后按词排序。

## 启用键盘

安装应用后，按照设备类型完成设置。

**iPhone 和 iPad · iOS 或 iPadOS 27 及以上**

1. 打开系统「设置 → 通用 → 键盘 → 键盘 → 添加新键盘」，选择 **vvhisper**。
2. 如需语音输入，为 vvhisper 开启「允许完全访问」。打开 vvhisper 应用，授予麦克风权限，并在 **Voice Access** 查看启用状态。
3. 在输入框中长按地球键，选择 **vvhisper**。

**Android · Android 10 及以上**

1. 打开 **vvhisper**，轻点 **Enable vvhisper**，在系统设置中启用键盘。
2. 轻点 **Choose keyboard**，选择 **vvhisper**，在 **Try keyboard** 输入框中试打。
3. 如需语音输入，授予麦克风权限。打开 **Voice Access**，输入语音服务管理员提供的邀请码，轻点 **Pair device**。邀请码有效期为 10 分钟。

## 哪些数据会离开设备？

语音输入需要联网。语音识别会将音频发送给 Seed ASR。润色和翻译会将转写文本发送给火山方舟（Ark）。润色时还会附上你在语音词典中添加的词条。键盘在打字时自动学习的词只保存在本机。

iPhone、iPad 和 Android 键盘向 Cloudflare Worker 申请凭证，音频直连豆包语音识别 2.0，润色和翻译文本直连火山方舟。设备分组共用 4 个轮换的语音 Key，方舟凭证单独签发。旧版代理客户端仍沿用原有路径。

## 从源码构建

在仓库根目录运行对应平台的命令。默认的调试版本无需配置语音服务即可体验离线打字。

| 平台指南 | 环境要求 | 构建命令 |
| --- | --- | --- |
| [iOS 和 iPadOS](ios/README.md) | Apple 芯片 Mac、Xcode 27+、XcodeGen、Python 3.9+，以及应用和键盘扩展的 Apple 签名配置 | `./ios/build.sh` |
| [Android](android/README.md) | JDK 17 或 21、Android SDK 35、Python 3.9+ | `(cd android && ./gradlew :app:assembleDebug)` |

首次构建时，脚本会下载 384 MB 的万象语言模型，并将其与键盘一起打包。关闭整句预测不会减小下载体积。

### 自行构建的版本如何使用语音

仓库不包含任何服务商密钥，自行构建的版本默认只有离线打字。作者的语音服务不接受这些版本：iOS 端只接受由作者签名并通过 TestFlight 或 App Store 安装的版本，Android 端每台设备都需要作者发放的一次性配对码。如需语音功能，请使用你自己的豆包语音和火山方舟账号。

构建分发版本前，请按照[语音服务部署指南](server/README.md)配置服务，并将服务的 HTTPS 源地址导出为环境变量 `VV_SERVICE_URL`。两端均需要 [Worker 的临时凭证接口](server/README.md#direct-mobile-credentials)。iOS 使用 App Attest，Android 使用一次性配对码。

请勿将服务商密钥或个人 JSON 配置文件提交到 Git。未设置服务地址的本地调试版本可以使用从个人配置文件导入的密钥。

## Mac 版现状

vvhisper 已停止开发和发布 macOS 版本。[Mac 源码](macos/)保留供参考。旧版 Mac 安装包已下架。

Siri Remote 和 Soundcore Work 的支持由独立的 Mac 工具 [VibeBridge](https://github.com/mmmmmmarcus/VibeBridge) 继续维护。它可以让其他应用将这些设备用作麦克风。VibeBridge 目前是私有仓库。

## 许可协议

vvhisper 采用 [MIT 许可协议](LICENSE)。第三方组件沿用各自的许可协议。
