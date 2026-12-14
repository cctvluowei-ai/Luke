# LumaPlayer · 流光

A small macOS player for checking cuts and subtitles in local footage.
Swift/AppKit controls sit above a C bridge to libmpv. The interface is in Chinese.

流光是一个面向本地视频的 macOS 播放器。打开素材默认从头播放。用方向键找到剪辑点，再用逗号和句号逐帧检查切点或字幕。0.2.0 为源码预览版，尚未完成真机回归。

## Build on macOS · 在 Mac 上构建

Target: macOS 14 or newer, Xcode Command Line Tools, and a matching-architecture libmpv 2 runtime.
Install IINA in /Applications or ~/Applications, or install mpv via Homebrew (`brew install mpv`).
The player looks for libmpv.2.dylib in the app bundle, IINA and the standard Homebrew library paths. No playback libraries are included.

在 Mac 上安装 Xcode 命令行工具和带有 libmpv.2.dylib 的 IINA 或 mpv。在源码根目录运行：

```sh
./Tests/check.sh
./build.sh
open .build/LumaPlayer.app
```

The build uses an ad hoc signature for local testing. If playback fails, check that the library matches the CPU and that its dependencies are installed.
本地构建使用临时签名。HDR 视频映射至 SDR 显示，不能用于 HDR 调色验收。后退一帧的速度和精度取决于解码器与素材索引。

## Controls · 操作

| Key | Action | 功能 |
| --- | --- | --- |
| ⌘O | Open a file | 打开文件，也可拖入 |
| Space | Play or pause | 播放或暂停 |
| , / . | Previous / next frame | 上一帧 / 下一帧 |
| ← / → | Seek 10 seconds | 后退 / 前进 10 秒 |
| ↑ / ↓ | Volume | 调节音量 |
| ⌃⌘F | Full screen | 全屏 |

Use the bottom bar to switch audio or subtitle tracks. Use 字幕 → 载入字幕文件… to attach a local subtitle file.

## Testing and contributions

Run `./Tests/check.sh` on macOS or Linux to exercise the C bridge without media. The macOS workflow also compiles and signs the app. See [the playback checklist](Tests/README.md) for manual testing. Report the OS, chip, libmpv version, codec, expected behavior and steps to reproduce. Use synthetic media instead of private footage.

## License

GPL-3.0-only. See [LICENSE](LICENSE). IINA and mpv are separate projects with their own licenses.
