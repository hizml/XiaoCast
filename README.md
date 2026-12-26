# 小爱投音 · XiaoCast

从 Mac 菜单栏选择小爱音箱，单独发送咪咕音乐的播放声音。无需 NAS。非小米或咪咕官方产品。

## 本地构建

目前面向 Apple Silicon、macOS 14.2 及以上、Xcode 命令行工具。需要 Homebrew 的 Python 3 和带 libmp3lame 的 FFmpeg，路径为 /opt/homebrew/bin。只使用 Python 标准库。

    brew install python ffmpeg
    bash build.sh
    open build/小爱投音.app

首次使用时允许本地网络和系统音频录制。打开咪咕音乐播放歌曲，点击菜单栏“小爱”，选择音箱。首次授权后若未找到，点“重新搜索音箱”。停止投放可恢复本地输出。重编译使用本地临时签名，可能需重新授权。

## 范围和隐私

只对 com.migu.migumobilemusic 创建 Core Audio 进程音频 tap。FFmpeg 实时编码 MP3，音箱通过局域网 HTTP 拉流，无录音文件。仅在受信任的家庭网络使用，HTTP 未加密，IP 地址校验不能替代身份认证。会有数秒延迟。部分受保护音频可能无法采集。

自动发现仅适配同网段 IPv4、Mi, Inc. S12、9999 端口及 UUID 描述路径。先运行 python3 check.py 可在本机检查设备，请勿原样公开输出。当前版本已通过构建及两台 S12 发现测试，前一版固定地址完成了实听。自动发现版完整播放仍待复测。

main.m 管理菜单及音频采集，check.py 负责 SSDP 和 UPnP，server.py 负责转码、临时 HTTP 服务和播放控制。使用者自行安装 FFmpeg。本包未附带第三方二进制。

## 开发

运行 `python3 -B -m unittest` 可离线检查地址过滤和设备描述解析。请不要在 issue 中贴出设备描述原文、家庭地址、设备名或未脱敏的日志。

本项目原创代码采用 MIT 许可证。第三方依赖按各自许可证使用。
