# Screen Sound Recorder

[English](../../README.md) | 简体中文

[![Release](https://img.shields.io/github/v/release/hsiong/mac-screen-sound-recorder)](https://github.com/hsiong/mac-screen-sound-recorder/releases/latest) [![License](https://img.shields.io/badge/license-Apache--2.0-blue)](../../LICENSE)

**在 Mac 上框选任意区域录屏，同时录下电脑的声音和您说话的声音，不用装虚拟声卡。**

在 macOS 14 上，自带录屏（Shift + Command + 5）能录麦克风，但录不了电脑正在播放的声音。Screen Sound Recorder 保留了同样简单的用法：拖出范围，点录制，并补上缺少的声音。

![框选的区域，下方的控制条可以选择录电脑声音、选麦克风和开始](../images/readme/select-area.png)

*在一处选好区域、电脑声音和麦克风。框里的页面是示例内容。*

## 特点

- **两种声音录进同一个 MP4。** 可以都录，也可以只录电脑声音或只录说话声。
- **屏幕上任意区域。** 可以拖动、移动和缩放，下次会记住位置。
- **看得到声音有没有录进去。** 两种声音各有一根音量条，录完会写明每种声音有没有录到。
- **支持蓝牙耳机。** 蓝牙耳机一用麦克风，声音格式就会变，所以格式是从每一段声音里读出来的，不靠假设。
- **内容只留在您的 Mac 上。** 软件没有联网代码，也不留临时副本。

![录制时的控制条和两根音量条，以及录完后的提示卡片](../images/readme/recording-and-result.png)

*左：录制中。右：录制后。两者都不会出现在视频里。*

## 安装

需要 macOS 13 或更新的系统。目前在 macOS 14、Apple 芯片的 Mac 上使用过；Intel 版只通过了自动检查。

### 下载

1. 从[最新版本](https://github.com/hsiong/mac-screen-sound-recorder/releases/latest)下载 zip 并解压。
2. 把 **Screen Sound Recorder** 拖到“应用程序”。
3. 打开它。软件没有经过苹果公证，所以第一次会被 macOS 拦下。macOS 13 和 14：右键点软件，选**打开**。macOS 15 及以上：到**系统设置 › 隐私与安全性**，点**仍要打开**。

如果不想打开苹果没有检查过的软件，可以自己编译。

### 自己编译

需要苹果的命令行工具（`xcode-select --install`），不需要完整的 Xcode。

```bash
git clone https://github.com/hsiong/mac-screen-sound-recorder.git
cd mac-screen-sound-recorder
sh scripts/build_app.sh --install
```

### 授权

从“应用程序”里打开 **Screen Sound Recorder**。macOS 会请求三个权限：

1. **录屏。** 点 **Open System Settings**（打开系统设置），打开 Screen Sound Recorder 的开关，再点 **Quit & Reopen**（退出并重新打开）。
2. **麦克风。** 只有录说话声时才需要。
3. **桌面文件夹。** 用来把视频存到桌面。

> macOS 把这些权限和某一次编译的版本绑定，所以每次更新后都会重新询问。如果开关已经打开却录不了，请把它从列表里移除，再重新添加。

## 使用

1. 按 **Ctrl + Shift + 5**。注意是 Ctrl，不是自带录屏用的 Command。
2. 拖出要录的区域。
3. 选择要录的声音。只录电脑声音时，把 **Voice** 改成 **Don't record my voice**。
4. 点 **Start** 或按回车。
5. 再按一次 **Ctrl + Shift + 5**，或点 **Stop**。

视频存在**桌面**，不会自动删除。

点菜单栏图标可以打开录像文件夹，还有这些选项：

| 选项 | 作用 |
| --- | --- |
| Boost a quiet voice | 说话太轻时自动调大。默认打开；底噪也会跟着大一点，但有上限。 |
| Open at login | 登录时自动打开，默认关闭。 |
| Language | 英文（默认）或中文。 |

## 使用须知

- 同时录两种声音时**请戴耳机**。用扬声器外放时，麦克风会把电脑的声音再收一遍，产生回声。
- 一次只能录一块屏幕上的一个区域。
- 区域越大，文件越大。在 Retina 屏幕上录 1300 × 900 点的区域，每分钟约 180 MB。
- 磁盘剩余不到 1 GB 时不会开始录；录制中快满了，会提前停止并保存。
- 如果软件或电脑意外停止，最后几秒可能丢失，其余部分仍能播放。

## 工作原理

画面和电脑声音来自 ScreenCaptureKit，麦克风来自 AVFoundation。两种声音都转成 48 kHz，按时间对齐后混合，直接写进最终的 MP4。

蓝牙声音晚到 1 秒以内不会丢。麦克风断开或没有声音时会自动重连，期间电脑声音照常录制。

| 文件夹 | 内容 |
| --- | --- |
| `Sources/Core` | 屏幕、麦克风、混音和写视频 |
| `Sources/UI` | 框选、控制条和结果卡片 |
| `Sources/App` | 菜单栏、快捷键、权限和录制流程 |
| `Checks` | 自动检查 |

## 开发

```bash
sh scripts/check.sh                 # 检查声音、视频写入和区域选择
sh scripts/build_app.sh             # 编译到 build/
sh scripts/render_readme_images.sh  # 更新本页的图片
```

这些检查把模拟的画面和声音送进真实的录制代码，再读回生成的 MP4，覆盖耳机格式、格式中途变化、声音晚到、设备断开和无效数据。检查不需要任何权限，也不会录您的屏幕和麦克风。

## 许可证

[Apache License 2.0](../../LICENSE)
