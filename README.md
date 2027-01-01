# ColorOS-AudioLatencyFix

解决 ColorOS / OxygenOS 等 OEM ROM 上音游常见的 **开局无声 → 声音延迟 → 音画不同步 → 游戏跳播掐掉一段音乐** 问题。

## 原理

OEM 音频栈在空闲时会让 AudioFlinger 输出线程进入 standby（AOSP 默认 3 秒），并关闭 HAL PCM / DSP / 智能功放；下一局开始时要重新 `pcm_open`、切音频路由、初始化音效，造成数百毫秒冷启动静音。同时媒体流可能被强制走 deep buffer，AAudio 也可能被禁掉 MMAP/NOIRQ，导致输出延迟大且抖动。

模块分两层处理：

### 1. 系统属性（`module/system.prop`，均对照 AOSP 源码/文档）

| 属性 | 值 | 依据 |
|---|---|---|
| `ro.audio.flinger_standbytime_ms` | `86400000` | `frameworks/av/services/audioflinger/Threads.cpp:getStandbyTimeInNanos()`，默认 3000 ms，禁止输出线程 standby |
| `audio.deep_buffer.media` | `false` | `AudioPolicyManager.cpp`，禁止媒体流绑定 deep buffer |
| `aaudio.mmap_policy` | `2` | AOSP AAudio：AUTO，HAL 支持则启用 MMAP/NOIRQ，否则自动回退 |
| `aaudio.mmap_exclusive_policy` | `2` | AUTO，允许 EXCLUSIVE，失败回退 SHARED |

### 2. `audio-warm` 原生守护（`src/audio_warm.c`）

ColorOS AIDL HAL 上，AAudio `LOW_LATENCY` 与 AudioTrack / OpenSL ES 走**两条不同输出线程**（`AudioMmapOut_*` 与 `AudioOut_*`），只暖一条不够。守护程序同时持有两条 `SHARED` + `USAGE_GAME` 输出流，持续写入 **-90 dBFS（±1 LSB）dither**：听不见，但能防止 DSP / 功放的静音检测下电，且不抢占游戏申请 EXCLUSIVE MMAP 流。可选通过 `/dev/cpu_dma_latency` 限制 CPU 深度休眠。

## 目录结构

```
.
├── README.md
├── LICENSE
├── build.sh                 # 交叉编译 audio-warm 并打包可刷入 ZIP
├── src/audio_warm.c         # AAudio 双流保温守护源码
└── module/                  # KernelSU 模块源码（bin/audio-warm 由 build.sh 生成）
    ├── module.prop
    ├── system.prop
    ├── customize.sh
    ├── post-fs-data.sh
    ├── service.sh
    ├── boot-completed.sh
    ├── hotinstall.sh
    ├── action.sh
    ├── uninstall.sh
    ├── config/user.conf     # 用户可调项
    ├── config/extra.props   # 额外的 resetprop 覆盖
    └── scripts/             # common.sh / tune.sh / diag.sh
```

仓库只包含源码，不含任何编译产物；刷入包由 `build.sh` 在临时目录编译并生成到 `dist/`，构建后源码树保持干净。

## 编译与安装

需要 Android NDK r21e+（支持 `aarch64-linux-android28-clang`）：

```sh
export ANDROID_NDK_HOME=/path/to/android-ndk   # 也可由 build.sh 自动探测
./build.sh
# 产物：dist/ColorOS-AudioLatencyFix-<version>.zip
```

- 要求：**arm64、Android 9+（API 28+）、KernelSU**；SELinux Enforcing / Permissive 均可。
- KernelSU Manager → 模块 → 从存储安装生成的 `ColorOS-AudioLatencyFix-v*.zip`，或：
  ```sh
  su -c 'ksud module install /data/local/tmp/ColorOS-AudioLatencyFix-v1.2.0.zip'
  ```
- 模块启用了热安装（`MODULE_HOT_INSTALL_REQUEST`），安装后会立即 `resetprop` 并拉起守护进程，所以提示「不需要重启」；重启一次可让 `system.prop` 从开机最早阶段生效。

## 配置与验证

编辑 `/data/adb/modules/coloros_audio_latency_fix/config/user.conf` 后执行：

```sh
su -c '/data/adb/modules/coloros_audio_latency_fix/action.sh apply'
su -c '/data/adb/modules/coloros_audio_latency_fix/action.sh status'
su -c '/data/adb/modules/coloros_audio_latency_fix/action.sh diag'   # 输出 /data/local/tmp/ksu-audio-diag.txt
```

常用开关：
- `WARM_LEGACY=0`：只保温 AAudio MMAP 通路（省电，但 AudioTrack/OpenSL ES 游戏可能仍有冷启动）
- `PM_QOS_USEC=0`：额外持有 `/dev/cpu_dma_latency`（降低唤醒延迟，增加耗电）
- `HW_BURST_MIN_USEC=1000`：降低 AAudio burst（更低延迟，余量变小）
- `config/extra.props`：针对特定 ROM 的额外 `resetprop` 覆盖，按需填写

验证保温效果：

```sh
su -c 'dumpsys media.audio_flinger | grep -E "Output thread|Standby:|Tracks"'
logcat -d -s audio-warm:I
```

应看到 `AudioOut_*` 与 `AudioMmapOut_*` 各有一条 `Standby: no` 的输出线程及 `xruns=0`。

## 许可

MIT，详见 [LICENSE](LICENSE)。
