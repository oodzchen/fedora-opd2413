# 整体架构

目标：一加平板 2 Pro 上运行**标准、可变的 Fedora 45 aarch64 + KDE Plasma**，与 ColorOS 双启动。
Fedora 的软件包原样安装、由 dnf 管理；设备适配只通过几个独立的 RPM 加进去。

## 1. 分层

```
┌──────────────────────────────────────────────────────────────┐
│ 桌面策略   opd2413-desktop：缩放、电源键、合盖、屏幕键盘等默认值   │ 换桌面时重写
├──────────────────────────────────────────────────────────────┤
│ 集成层     kernel-install 钩子、dracut 配置、ESP 布局            │ 换发行版时重写
├──────────────────────────────────────────────────────────────┤
│ 设备层     opd2413-device：udev、ufs-guard、地址服务             │
│            opd2413-audio：UCM、AudioReach 拓扑                   │ 与发行版基本无关
│            opd2413-sensors：hexagonrpc、libssc、iio-sensor-proxy │
├──────────────────────────────────────────────────────────────┤
│ 硬件层     kernel-opd2413：内核、模块、DTB                        │
│            opd2413-firmware：原厂固件（本地构建，不分发）          │ 与发行版无关
├──────────────────────────────────────────────────────────────┤
│ 发行版     Fedora 45 官方仓库的软件包，不修改                      │
├──────────────────────────────────────────────────────────────┤
│ 启动链     ABL → kShimC → U-Boot → systemd-boot（已固化，不动）   │
└──────────────────────────────────────────────────────────────┘
```

规则：

- 不修改 Fedora 自己的文件。必须替换的组件（例如带补丁的 Mesa、iio-sensor-proxy）单独成包，
  上游或 Fedora 支持后删除。
- 硬件层不依赖桌面、显示管理器或固定账户。
- 本机唯一数据（校准、MAC、蓝牙地址、传感器 registry）不进任何包，安装时从本机导入。
- 不做统管一切的常驻服务。

## 2. 启动链

```
开机 → OEM ABL（不替换）
     → boot_b 里的 kShimC 菜单（ColorOS / Fedora / Fedora boot menu，10 s；记住上次选择，记录在 ESP 的 KSHIM.CHO，见 BOOT-CONTROL.md）
        ├─ ColorOS：原 Android 内核，原样交接
        ├─ "Fedora"：          U-Boot quiet 模式，不显示菜单，启动 systemd-boot 默认项
        └─ "Fedora boot menu"：U-Boot menu 模式，显示 systemd-boot 菜单（回滚入口，不倒计时）
     → U-Boot（嵌在 boot_b 里，UFS 只读）
        从 LUN0 上 PARTLABEL=ARMADA 的 FAT 分区加载：
          /dtbs/qcom/sm8750-oneplus-pad2pro.dtb
          /EFI/BOOT/BOOTAA64.EFI（systemd-boot）
        然后 bootefi，把这份 DTB 交给 EFI
     → systemd-boot 读 ESP 上的 /loader/entries/*.conf
     → Linux EFI stub → initramfs → Fedora 根
```

这条链对发行版一无所知，所以换成 Fedora **不需要重写 `boot_b`**，只要满足三个约定：

1. ESP 的分区名仍是 `ARMADA`，仍是 FAT。
2. DTB 在 ESP 的 `/dtbs/qcom/sm8750-oneplus-pad2pro.dtb`。
3. systemd-boot 在 `/EFI/BOOT/BOOTAA64.EFI`，内核和 initramfs 都在 ESP 上
   （systemd-boot 只能读 FAT；U-Boot 的 UFS 驱动只读且有白名单）。

菜单项标题写在 `boot_b` 里，2026-11-11 已改为 "Fedora"、去掉 U 盘入口（`boot_b` fedora1）。分区名仍是 `ARMADA*`（改要动 GPT）。

### Fedora 侧的集成方式

- 用 Fedora 自带的 `kernel-install`，布局 `bls`：每个内核装到 ESP 的
  `/fedora/<kver>/{linux,initrd,<dtb>}`，条目写到 `/loader/entries/fedora-<kver>.conf`。
  设置放在 `/usr/lib/kernel/install.conf.d/50-opd2413.conf`
  （`/usr/lib/kernel/install.conf` 本身属于 `systemd-udev`，不能由我们的包提供）。
- `/usr/lib/kernel/devicetree` 指定 DTB，`kernel-install` 会把它拷进条目目录并写 `devicetree` 行。
- 内核命令行在 `/etc/kernel/cmdline`，条目前缀在 `/etc/kernel/entry-token`（`fedora`）。
  这两个文件含本机信息，由安装步骤生成，不进包。
- 插件 `95-opd2413-dtb.install` 把正在安装的内核的 DTB 同步到约定 2 的固定路径。
- `/usr/share/dnf5/libdnf.conf.d/50-opd2413-kernel.conf` 排除 Fedora 自己的 `kernel*` 包：
  它们装上后会成为 ESP 上最新的条目，而这台机器启动不了通用内核。
- systemd-boot 本体用 `bootctl --esp-path=/boot/efi --no-variables update` 更新（U-Boot 的 EFI 没有持久变量）。
  2026-11-11 起 ESP 上是 Fedora 45 的 262.1，旧的 259 由 bootctl 留作 `systemd-boot-fallbackaa64.efi`。
- `dracut-config-rescue` 的 kernel-install 插件被 `opd2413-device` 屏蔽（ESP 放不下第二个 initramfs）。
- 不装 GRUB 和 shim。

内核实际用的是条目里 `devicetree` 行指定的那份：systemd-boot 用它替换 U-Boot 交给 EFI 的设备树，U-Boot 再通过 EFI 设备树
修补协议补上 `/chosen` 和内存等信息。2026-11-11 真机验证（条目 DTB 里加的标记属性出现在 `/proc/device-tree/chosen`，
`u-boot,version` 也在）。所以每个内核用自己同次构建的 DTB，回滚内核时 DTB 一起回滚；固定路径那份只给 U-Boot 自己用，
也是没有 `devicetree` 行的条目的兜底。

### ESP 容量

ESP 512 MiB（FAT16）。当前留在 7.2.15（未压缩内核 `Image` 约 64 MB + 设备上生成的 hostonly initramfs 约 63 MB），单套内核在 ESP 上约占 124–128 MB：

- `installonly_limit=2`（`opd2413-device` 设置），通过 `dnf` 安装时自动保留两套内核；若手工用 `rpm -ivh` 保留最多三套（1 个当前 + 2 个回退），ESP 仍可留出约 140 MB 空闲。
- 未来若在 M6 跟进 Fedora 7.3+ 内核配置，可启用 `EFI_ZBOOT` 进一步压缩内核体积。

## 3. 存储布局

UFS LUN0（4 KiB 扇区），不改分区表：

| 分区 | 名称 | 大小 | 用途 |
|---|---|---|---|
| sda1–14 | 原厂 | — | 不动，Linux 下只读 |
| sda15 | `userdata` | 204 GiB | Android 数据，Linux 下只读 |
| sda16 | `ARMADA` | 512 MiB | ESP，FAT16，挂在 `/boot/efi`。Fedora 的内核和 initramfs、systemd-boot、固定路径的 DTB、`KSHIM.CHO` |
| sda17 | `ARMADA_BOOT` | 1 GiB | 原 Armada 的 ext4 `/boot`。Fedora 不需要，用途待定 |
| sda18 | `ARMADA_ROOT` | 254.5 GiB | btrfs（zstd:1）。Fedora 的根在子卷 `fedora`，home 在子卷 `fedora-home` |

分区名保留 `ARMADA*`：U-Boot 按名字找 ESP，ufs-guard 按名字放行写入。

Fedora 是在运行中的 Armada 里装进新子卷的（没有重新 mkfs），首次启动验收后删除了 Armada 的
`root`、`var`、`home` 三个子卷（2026-11-11）。过程见 [M1-INSTALL.md](M1-INSTALL.md)。

其余 LUN（1–5）在 Linux 下整盘只读。

## 4. 软件包

全部放在本仓库 `packaging/`，构建产物进本地 dnf 仓库（后续可换 COPR；固件包永远只在本地）。

| 包 | 内容 | 层 |
|---|---|---|
| `kernel-opd2413` | `/usr/lib/modules/<kver>/{vmlinuz,dtb/,kernel/…}`，布局与 Fedora 内核包一致，由 `kernel-install` 部署 | 硬件 |
| `opd2413-firmware` | `/usr/lib/firmware/` 下的原厂固件，附逐文件 SHA-256 清单。从用户自己的 OTA 提取，**不分发** | 硬件 |
| `opd2413-device` | udev 规则（含 `ufs-guard`、UFS `mq-deadline`、Pogo 键盘 hwdb）、dracut 配置（早期固件列表）、`kernel-install` 插件、`boot-select`、合盖输入抑制/延迟休眠、pstore 留存与内存/KWin/zram 调优 | 设备 + 集成 |
| `opd2413-audio` | UCM 配置、AudioReach 拓扑与蓝牙耳机断开防意外外放 WirePlumber 策略 | 设备 |
| `opd2413-sensors` | hexagonrpc、libssc、带补丁的 iio-sensor-proxy、传感器配置 | 设备 |
| `opd2413-libcamera` | 下游覆写 `libcamera` / `python3-libcamera`（含 Adreno 830 GPU ISP 着色器/调校、simple 管线 ZSL 双流与跨进程链路清理修复） | 设备 / 媒体 |
| `opd2413-camera` | 原生 `PySide6` 双流 ZSL 多帧 RAW10 HDR+ 相机 GUI（`opd-camera`）与命令行工具（`opd-camera-cli`） | 桌面应用 |
| `opd2413-face` | 锁屏/PAM/polkit 人脸认证守护进程与 Qt 录入向导 | 设备 / 安全 |
| `opd2413-polkit-kde` | 下游覆写 `polkit-kde`（在授权弹窗增加显式“开始人脸识别”按钮） | 桌面 / 安全 |
| `opd2413-kscreenlocker` | 下游覆写 `kscreenlocker`（修复快速重锁复用旧 `QProcess` 导致 `kill(0, SIGUSR1)` 误杀 `kwin_wayland`） | 桌面 / 安全 |
| `opd2413-libinput` | 下游覆写 `libinput`（Pogo 触控板 ColorOS 16 加速曲线、轻击容差、串口平滑与 slot 0 起步双指防误抑制） | 设备 / 输入 |
| `opd2413-netshare` | 跨设备 BLE + 5 GHz P2P 自动网络共享服务、蓝牙音频角色隔离与托盘界面（配套 Android APK 见 `netshare/android/`） | 设备 / 网络 |
| `opd2413-gaming` | 游戏性能基座：sysctl、udev（16 ms GPU polling/`/dev/ntsync`）、`teo` tmpfiles、PipeWire 防爆音底限、`opd-game` 与无风扇 `opd-power` | 设备 / 性能 |
| `opd2413-stylus` | 手写笔集成：`libinput` 设备组防误触、`CPS8601` 吸附/电量/蓝牙自动配对守护进程、BLE HID `KEY_F21` 侧键拦截自定义（`/dev/uinput`）、`OPD Pen` Qt6 实时感应监控界面及 KDE 原生 `StatusNotifierItem` 硬件托盘 | 设备 / 桌面 |
| `opd2413-desktop`（规划中，未独立成包） | KDE 默认值（缩放、电源键与合盖行为、屏幕键盘）；目前部分由 `opd2413-device` 与每用户配置承载（见 `TECH-DEBT.md` `#44`） | 桌面策略 |

> 注：Fedora 45 自带的原生 Mesa（26.2.6+）已直接支持 Adreno 830 硬件渲染，无需单独维护 `opd2413-mesa`。

需要编测的 `aarch64` 用户态包（`opd2413-libcamera`、`opd2413-sensors`、`opd2413-face`、`opd2413-camera`、`opd2413-polkit-kde`、`opd2413-kscreenlocker`、`opd2413-libinput`）默认通过 SSH 在平板 Fedora 上原生编译打包（并保留 `--local` 宿主机固化容器回退）；详细流程见 [BUILD.md](BUILD.md)。

现役内核版本号用 `7.2.15-<N>.opd2413`（M1 阶段曾用 `7.2.6-<N>.opd2413`），每次构建 `N` 加一、不复用（模块 BTF 与内核必须同次构建，旧模块配新内核会加载失败）。
一个版本号不能是另一个的前缀：kernel-install 卸载内核时会删除所有 `fedora-<kver>*.conf`。

## 5. 内核路线

- **M1（已完成）**：原样沿用 Armada 分支已真机验证的 7.2.6 内核，仅补充显示/SELinux/netfilter 配置并重新打成 RPM，验证 Fedora 45 用户态与桌面硬件渲染。
- **M3 / M4（现役主力，2026-11-11 调整确认）**：留在 Linux **7.2.15** 基线（与 `erhai` / `yzddmr6/linux-sm8750` 基础对齐），在 Armada 补丁序列与板级 DTS 之上，按功能逐项严格合入休眠（`s2idle`）、充电（9 V PD / PPS）、蓝牙、摄像头、传感器、麦克风、Pogo 键盘/触控板、显示与夜览、Type-C 扩展坞（USB 3.2 + DP/HDMI + PD）、游戏调优与手写笔（`CPS8601` + `NT36536`）等改动，每项单独上机验收。目前稳定在 `7.2.15-55.opd2413`，详见 [kernel/README.md](../kernel/README.md) 与 [kernel/opd2413-7.2/README.md](../kernel/opd2413-7.2/README.md)。
- **M6（暂停）**：曾尝试切到 Fedora 45 的 7.3.3 内核基线（[M3-KERNEL.md](M3-KERNEL.md)），因 7.3 上 GPU/GMU、Wi-Fi 与音频引入新回归且上游尚未迁移至 7.3，已暂缓跟进，待上游及 `yzddmr6/linux-sm8750` 推进至新大版本后再评估。

补丁来源和修改说明记在 `kernel/PATCHES.md`。

## 6. 原厂固件与专有部分

ColorOS 的内核模块（6.6 GKI）和 HAL（bionic）不能在 Fedora 上加载。能从 ColorOS 拿的是：

| 类别 | 内容 | 来源 |
|---|---|---|
| 远端处理器固件 | ADSP、ADSP DTB、SoCCP（CDSP 待评估） | OTA 的 `modem` 分区 |
| GPU / 视频 | `gen80000_zap.mbn`（OnePlus 签名）、`vpu35_4v.mbn` | OTA 的 `vendor` |
| 触控 | `nt36536-xn242.bin` | OTA 的 `dtbo` 内嵌数据 |
| 功放 | `aw88261_acf.bin` | OTA 的 `odm` |
| 手写笔无线充电 | `cps8601_firmware.bin`（`0x011e`） | OTA 的 `odm`（`/odm/firmware/wireless_pen/24926/`） |
| Wi-Fi / 蓝牙 | regdb、板级数据、`gng*` | OTA 的 `odm` / `vendor` / `bluetooth`（当前 9 个 WCN7860 文件暂用 ROCKNIX/Armada 来源） |
| 传感器配置 | SSC json 与 registry | OTA 的 `vendor` / `odm`，registry 来自本机 `persist` |
| 本机身份与校准 | Wi-Fi MAC、蓝牙地址、扬声器校准 | 只能来自本机 |
| 参考答案 | 运行时设备树、寄存器时序、上电顺序 | 本机只读采集 |

通用固件优先用 Fedora 的包。2026-11-10 核对 Fedora 45 仓库：`qcom-firmware` 已有 Adreno 830 的
`gen80000_{sqe,gmu,aqe}`；`atheros-firmware` 只有 WCN7850，**没有 WCN7860**，蓝牙的 `gng*` 也没有，
所以这 9 个文件暂时由 `opd2413-firmware` 提供，Fedora 收录后删除。

**不支持、也不计划支持**：SUPERVOOC / UFCS 快充、指纹、原厂相机算法（ICP）、Widevine / HDCP、
NFC。详见 [HARDWARE.md](HARDWARE.md)。

## 7. initramfs

- 用 dracut，在设备上以 hostonly 模式生成（约 63 MB；仅首次在 chroot 里离线安装时使用非 hostonly 模式，避免误探测宿主环境）。
- dracut 模块 `90opd2413` 负责把下面的固件装进去，清单取自 `opd2413-firmware` 自带的哈希清单。
- 这几样固件驱动探测时就要用，但不能通过 `MODULE_FIRMWARE` 自动发现，必须显式装进 initramfs：
  触控固件、GPU zap 与 SQE / GMU / AQE、ADSP 与 SoCCP、功放 ACF、音频拓扑。
  缺了它们不会启动失败，只会让触控和 GPU 静默失效（Armada 上踩过，见 armada 计划文档 §19.44）。
- 清单里的文件缺一个，initramfs 生成就失败。

## 8. 更新与回滚

- 用户态：`dnf upgrade`，和普通 Fedora 一样（注意 `libcamera*`、`libinput*`、`kscreenlocker*`、`polkit-kde` 四个下游修补包在 Fedora 上游发新版时可能被覆盖，升级前需核对）。
- 内核：先通过 `boot-select default` 锁定稳定内核，再装新的 `kernel-opd2413` → `kernel-install` 写新条目 → `boot-select next` / `tablet-reboot.py --entry` 一次性测试。
  启动失败时在 kShimC 里选 "Fedora boot menu"，从 systemd-boot 菜单选旧内核。步骤和注意事项见 [KERNEL-UPDATE.md](KERNEL-UPDATE.md)。
- 根文件系统：btrfs 子卷，重大升级前可以手动快照。
- 救援：kShimC 选 "Fedora boot menu" 回退到旧内核，或进 ColorOS 后用 adb / fastboot 处理 ESP 与 `boot_b`。
- ColorOS OTA 会覆盖 `boot_b`：需要基于新 OTA 的 `boot_b` 重新把 kShimC + U-Boot 写回活动槽（流程待在 M5 整理）。

## 9. 仓库结构

```
AGENTS.md           规则与已确认的决定
docs/               架构、状态、工作日志、技术债、硬件清单
kernel/             补丁序列、DTS、配置、来源记录
packaging/          各 RPM 的 spec 和文件
device/             设备层文件（udev、dracut、kernel-install 插件等）
tools/              构建脚本（宿主机调度，用户态 ARM64 包默认经 SSH 在平板原生构建）与安装/控制脚本
tests/              离线测试
private/            （忽略）固件、备份、日志、本机数据
out/                （忽略）构建输出
```
