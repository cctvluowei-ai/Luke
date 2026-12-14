# Playback checks · 播放回归

Generate a six-second 25 fps test clip with FFmpeg, then open it in the app.

```sh
mkdir -p .build
ffmpeg -f lavfi -i testsrc2=size=640x360:rate=25 -t 6 -c:v libx264 -g 25 .build/check.mp4
```

1. Open the clip, pause halfway and press period. Verify the image advances and remains paused. Press comma to return to the preceding image.
2. Repeat with the playback menu. Test the beginning and end for crashes.
3. Close and reopen. Check the clip starts at zero, with no entry in the app's recent menu.
4. Drag in another file, switch audio tracks on a multi-track sample, load an SRT and toggle full screen.
5. Try opening a non-video file. Verify that a valid clip can still be opened afterwards.

记录芯片、系统版本、播放器版本、解码库来源及各步骤结果。请勿上传未公开素材或带个人目录的日志。
