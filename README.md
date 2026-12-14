# Fedora on OnePlus Pad 2 Pro (OPD2413)

在一加平板 2 Pro（OPD2413 / SM8750）上运行**标准、可变的 Fedora 45 aarch64 + KDE Plasma**，与 ColorOS 双启动。

Fedora 系统软件由 `dnf` 原样管理，设备适配通过独立的内核与用户态 RPM 包注入，不修改发行版自带文件。

## 当前支持情况（对照官方 ColorOS）

当前稳定基线：**`kernel-opd2413-7.2.15-55.opd2413`** + Fedora 45 aarch64 KDE Plasma（SELinux `Enforcing`、`firewalld` 启用）。

图例：`✅ 支持`（已真机通过） · `🟡 部分支持`（可用但较官方有差异或限制） · `⏸️ 未适配/待测` · `❌ 不支持`（硬件专有协议或 TEE 限制，不计划支持）

| 类别 | 功能特性 | 官方 ColorOS | Fedora 45 状态 | 详细说明与已知局限 |
|---|---|---|---|---|
| **显示与图形** | 屏幕显示与多点触控 | 3392×2400，多点触控 | ✅ 支持 | 原生分辨率、多点触控正常，已消除开机灰闪 |
| | 刷新率切换 | 最高 144 Hz / 智能可变刷新率 | 🟡 部分支持 | 支持 `120 / 60 / 30 Hz` 在线切换；无 144 Hz 与无缝 VRR |
| | 亮度与护眼色温 | 自动/手动亮度、护眼模式 | ✅ 支持 | 亮度调节与 KDE Night Light 色温正常 |
| | 熄屏低功耗 | 熄屏面板断电 | ✅ 支持 | DPMS 熄屏真断电（`~0.5–0.6 W`），唤醒稳定 |
| | GPU 3D 硬件加速 | Adreno 830 | ✅ 支持 | Fedora 原生 Mesa（freedreno / Turnip，无需下游补丁），已修复高内存压力下桌面卡死 |
| **输入与配件** | 官方 Pogo 磁吸键盘与触控板 | 打字、手势、防误触、OTA 升级 | 🟡 部分支持 | 打字、触控板手势、硬件掌触、休眠按键唤醒正常，并经 `libinput` 调校加速与双指防误抑制；不支持 MCU 固件升级（MCU 原生 ~160 ms 按键抑制与 ColorOS 一致） |
| | 官方智能手写笔（OPN2405） | 磁吸充电、压感/倾角、配对、笔记生态 | 🟡 部分支持 | `CPS8601` 磁吸充电与吸附提醒、`16384` 级压感 / ±`60°` 倾角 / 防误触、1 s BLE 自动配对与电量、侧键自定义、`OPD Pen` 监控与 KDE 托盘均已真机通过；满电持续吸附会持续打印 `pen full` 日志（`#48`），无原厂笔记专属生态 |
| | 霍尔磁吸合盖 | 合盖熄屏/锁屏、开盖唤醒 | ✅ 支持 | 支持合盖输入抑制、锁屏延迟休眠与开盖自动唤醒 |
| | 物理按键 | 电源键、音量键 | ✅ 支持 | 电源键睡眠/关机、音量调节正常；开机可操控 kShimC 菜单 |
| **无线与通信** | Wi-Fi（WCN7860） | Wi-Fi 7 / 5 GHz / 热点 | 🟡 部分支持 | 2.4/5 GHz 联网、国内调控域、5 GHz 非 DFS AP 及 `s2idle` 唤醒保持国家码均通过；MAC 地址非 Android 原厂地址（`#16`） |
| | 蓝牙（WCN7860） | 音频、键鼠、BLE | ✅ 支持 | 蓝牙音箱/耳机/键鼠/BLE 正常，内置耳机连接/断开防意外外放策略；BD 地址按序列号生成，与 Android 不同 |
| | 手机移动网络共享 | 跨屏互联 / 通信共享 | ✅ 支持 | 通过 [opd-netshare](netshare/) 实现手机 BLE 自动唤醒 + 5 GHz Wi-Fi Direct 共享移动网络（支持绕过手机 VPN/代理与热重连；手机端需按指引保活） |
| | NFC | 近场碰一碰 | ❌ 不支持 | 专有驱动，不在适配范围 |
| **音频与多媒体** | 内置六扬声器 | 立体声外放 + 功放保护 | 🟡 部分支持 | 6× AW88261 + AudioReach 正常外放；无原厂扬声器保护算法，当前固定安全增益（`−2.5 dB`，`#5`） |
| | 内置麦克风 | 录音、语音通话 | ✅ 支持 | WCD939x 录音与语音输入正常 |
| | 视频硬件解码 | H.264 / HEVC / VP9 硬解 | 🟡 部分支持 | Iris VPU 在 GStreamer / Showtime 下硬解 H.264 / HEVC；VP9 走软解规避停帧，浏览器/mpv 当前仍为软解 |
| | 流媒体 DRM 保护 | Widevine L1 / HDCP | ❌ 不支持 | 依赖 TEE 专有组件，高码率受保护流媒体不可硬解 |
| | 前后摄像头 | 拍照、录像、原厂影像算法 | 🟡 部分支持 | 前摄（8MP）/ 后摄（13MP + `cn3927` 物理自动对焦）可用，提供原生双流 ZSL 多帧 RAW10 HDR+ 相机（[opd2413-camera](packaging/opd2413-camera/)）；无原厂 ICP 算法，画质与防抖不及 ColorOS |
| **电源与休眠** | 电池信息与充电保护 | 电量显示、充电上限/旁路 | ✅ 支持 | 电量、充放电电流准确；支持通过 `opd-power bypass` 设定充电阈值实现插电旁路供电 |
| | 有线充电与快充 | 67 W SUPERVOOC / UFCS / PD / PPS | 🟡 部分支持 | 9 V PD（18 W）稳定可用；PPS 快充驱动已合入待实测；**SUPERVOOC / UFCS 专有快充不支持** |
| | 休眠与待机续航 | 深度待机 | ✅ 支持 | `s2idle` 深度休眠（CX 塌陷 + DDR 自刷新、UFS 唤醒恢复、Wi-Fi 国家码保持）；不支持传统 S3 `deep` 与休眠到磁盘 |
| **传感器与反馈** | 加速度 / 光感 / 陀螺仪 / 指南针 | 自动旋转、自动亮度、方向感应 | ✅ 支持 | 完整 SSC 传感器栈（`opd2413-sensors`），需首次从本机 Android `persist` 导入校准 registry |
| | 振动马达 | 触觉反馈 | ⏸️ 未适配/待测 | `qcom-hv-haptics` 驱动尚未适配与验收 |
| **USB-C 与扩展** | USB 2.0 / USB 3.2 Gen 2 | 双面高速传输、OTG | ✅ 支持 | 正反双面 10 Gbps 满速传输，4-lane DP 下保持 USB 2.0（KVM 键鼠/Hub）正常 |
| | 外接显示器与扩展坞 | USB-C DP/HDMI 输出 + PD | 🟡 部分支持 | 实测 USB 3.2 + 读卡器 + 4K@60 Hz + PD 供电同用稳定；外接双屏同时长熄屏时内置屏偶发背光黑屏，切一次刷新率或重插即可恢复（`#47`） |
| **安全与生态** | 人脸识别解锁 | 2D 人脸解锁 | ✅ 支持 | 通过 [opd2413-face](packaging/opd2413-face/) 支持锁屏、`sudo` 与 `polkit`（显式“开始人脸识别”按钮）解锁 |
| | 硬件指纹解锁 | 指纹识别 | ❌ 不支持 | 依赖 TEE trustlet 与专有 HAL |
| | 系统安全与双启动 | 原厂 Android 分区 | ✅ 支持 | SELinux `Enforcing`、`firewalld` 启用、`ufs-guard` 只读保护全部 Android 分区；通过 kShimC 菜单随时与 ColorOS 切换 |
| | 应用与游戏生态 | Android 应用生态 | ✅ 支持 | 标准 Fedora 45 KDE 生态；通过 [opd2413-gaming](packaging/opd2413-gaming/) 支持 Steam ARM64 / FEX-Emu / Proton 运行 PC 游戏（见 [docs/GAMING-STEAM.md](docs/GAMING-STEAM.md)）；不原生运行 Android 应用（可重启切回 ColorOS） |

> 完整进度、验收记录与技术债详情见 [docs/STATUS.md](docs/STATUS.md)、[docs/HARDWARE.md](docs/HARDWARE.md) 与 [docs/TECH-DEBT.md](docs/TECH-DEBT.md)。

---

## 如果你想在自己的平板上使用

本项目不提供开箱即用的刷机包，你需要自己完成以下 4 步准备和构建工作：

### 1. 准备双启动分区与引导链（前置条件）
本仓库**不包含**启动链改造和分区工具。**当前方案是在 ArmadaOS 的安装分区与引导链基础上进行覆盖性安装的**——直接复用其划分好的 `ARMADA`（ESP）、`ARMADA_BOOT`、`ARMADA_ROOT` 三个分区以及 `kShimC` + `U-Boot` 启动链，将 `ARMADA_ROOT` 替换为 Fedora。

如果你还没有双启动环境，从零开始调整分区与刷写 `boot_b` 的完整前置步骤请直接借鉴 **ArmadaOS**（`oneplus-pad-2-pro` 分支）。
> **安全红线**：切勿替换原厂 OEM ABL，切勿触碰 `persist`、`modem`、`abl` 等原厂固件分区。

### 2. 自备原厂固件
仓库**不分发任何原厂二进制固件**。你需要自行从本机或对应版本的 ColorOS OTA 中提取所需的固件（如 GPU、视频、Wi-Fi/蓝牙、DSP 及传感器校准/registry 文件），放入本地目录用于打包 `opd2413-firmware`。

### 3. 构建 RPM 软件包
在 Fedora x86_64 宿主机上安装构建与测试依赖（`rpm-build`、`podman`、`qemu-user-static`、`qemu-system-aarch64`、`mtools`、`zstd`），然后按两阶段构建：
1. **核心可启动包组（宿主机直接构建）**：参考 [kernel/README.md](kernel/README.md) 准备 `7.2.15` 内核构建产物，运行 `tools/build-kernel-rpm.sh`、`tools/build-firmware-rpm.sh`、`tools/build-device-rpms.sh` 构建核心 4 包（`kernel-opd2413`、`opd2413-firmware`、`opd2413-device`、`opd2413-audio`），用 `tools/collect-rpms.sh` 汇总到 `out/rpms/`，并运行 `tests/` 下的离线安装与启动测试；
2. **扩展功能包（按需构建）**：`opd2413-sensors`、`libcamera`/`opd2413-camera`、`opd2413-face`、`polkit-kde`、`kscreenlocker`、`libinput`、`opd2413-netshare`、`opd2413-gaming`、`opd2413-stylus`。其中需编译 `aarch64` 原生代码的包默认在已装好 Fedora 的平板上经 SSH 原生编译，首次装机或平板离线时可加 `--local` 退回宿主机 QEMU 容器。

具体命令、包清单与版本规则见 [docs/BUILD.md](docs/BUILD.md)。

### 4. 部署到平板
通过 SSH 将 `out/rpms/` 以及 `tools/install-rootfs.sh`、`tools/install-kernel.sh` 传到平板运行：
- `tools/install-rootfs.sh <用户名> <显示名>`：在 `ARMADA_ROOT` 的 btrfs 顶层创建子卷并安装 Fedora 45 KDE（支持用环境变量 `OPD_USER_PASSWORD`、`OPD_TIMEZONE`、`OPD_MIRROR` 自定义密码、时区与镜像源）；
- `tools/install-kernel.sh`：安装核心包并配置 ESP 引导条目；进入系统后再按需安装其余扩展包。

M1 首次装机的完整操作记录与避坑指南见 [docs/M1-INSTALL.md](docs/M1-INSTALL.md)，日常内核升级与回滚见 [docs/KERNEL-UPDATE.md](docs/KERNEL-UPDATE.md) 和 [docs/BOOT-CONTROL.md](docs/BOOT-CONTROL.md)。

---

## 文档导航

| 文档 | 说明 |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 整体架构、启动链、软件包分层与存储布局 |
| [docs/STATUS.md](docs/STATUS.md) | 当前实现进度与最新设备状态 |
| [docs/BUILD.md](docs/BUILD.md) | 全部 RPM 软件包构建分工与离线测试指南 |
| [kernel/README.md](kernel/README.md) | 内核基线（`7.2.15`）、补丁序列与构建说明 |
| [docs/M1-INSTALL.md](docs/M1-INSTALL.md) | M1 首次安装到机内的历史操作记录（从 Armada 迁移） |
| [docs/KERNEL-UPDATE.md](docs/KERNEL-UPDATE.md) | 内核升级、启动参数修改与回滚流程 |
| [docs/BOOT-CONTROL.md](docs/BOOT-CONTROL.md) | kShimC / systemd-boot 双层菜单与 `boot-select` 控制 |
| [docs/GAMING-STEAM.md](docs/GAMING-STEAM.md) | Steam ARM64 / FEX-Emu / Proton 与游戏性能调优指南 |
| [docs/HARDWARE.md](docs/HARDWARE.md) | 硬件清单与各模块复用来源 |
| [docs/TECH-DEBT.md](docs/TECH-DEBT.md) | 已知问题与待解决的技术债 |
| [docs/WORKLOG.md](docs/WORKLOG.md) | 开发与真机测试日志 |
| [AGENTS.md](AGENTS.md) | 仓库开发规范与设备安全规则 |

## 参考项目

- **ArmadaOS**：[oodzchen/armada](https://github.com/oodzchen/armada)（`oneplus-pad-2-pro` 分支）— 双启动分区方案、U-Boot 与基础内核移植
- **kShimC**：[oodzchen/kShimC](https://github.com/oodzchen/kShimC) — `boot_b` 启动菜单与 ColorOS / Linux 双启动切换
- **erhai（OnePlus Pad 2 Pro Mainline）**：[yzddmr6/onepluspad-2pro-mainline](https://github.com/yzddmr6/onepluspad-2pro-mainline) 与 [yzddmr6/linux-sm8750](https://github.com/yzddmr6/linux-sm8750)（原 `linux-sm8750-erhai` 已归档）— 内核特性（休眠、充电、蓝牙、摄像头、传感器、合盖、手写笔无线充电等）的主要参考来源
- **其他上游参考**：[linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc)、[xiaomipad-8pro-mainline](https://github.com/yzddmr6/xiaomipad-8pro-mainline) / [xiaomipad-6pro-mainline](https://github.com/yzddmr6/xiaomipad-6pro-mainline)（SSC 传感器栈）、[opencv/opencv_zoo](https://github.com/opencv/opencv_zoo)（YuNet / SFace 人脸识别模型）

## 许可证

本仓库代码与脚本默认采用 [GPL-2.0-only](LICENSE) 开源协议；引用的第三方补丁保留其原作者与原有许可证。原厂固件及本机私有数据不随仓库分发。
