# 构建软件包与离线测试

`noarch`、固件包及交叉编译内核打包在宿主机（`x86_64` Fedora）直接执行、不依赖平板；用户态需要编测 `aarch64` C++/Python 的包默认通过 SSH 调度平板的 SM8750 Fedora 原生执行（也可传 `--local` 退回宿主机 QEMU 容器）。所有产物统一归档到被 Git 忽略的 `out/` 下。

## 构建分工

### 核心可启动包（首次装机必需，纯宿主机产出）

| 脚本 | 打包内容 | 默认构建节点 | 备注 |
|---|---|---|---|
| `tools/build-kernel-rpm.sh` | `kernel-opd2413` | 宿主机打包（`aarch64-linux-gnu-gcc` 交叉编译产物） | 保留宿主机独立救砖/编包能力，源码准备见 [../kernel/README.md](../kernel/README.md) |
| `tools/build-firmware-rpm.sh` | `opd2413-firmware` | 宿主机 | 从本地固件目录按 `manifest.sha256`（73 个文件）逐一校验打包 |
| `tools/build-device-rpms.sh` | `opd2413-device`、`opd2413-audio` | 宿主机 | `noarch` 配置包，可单独指定 `opd2413-device` 或 `opd2413-audio` |

### 扩展与桌面增强包（按需构建）

| 脚本 | 打包内容 | 默认构建节点 | 兜底/备注 |
|---|---|---|---|
| `tools/build-netshare-rpm.sh` | `opd2413-netshare` | 宿主机 | `noarch` Python/systemd 包（配套手机端 APK 源码在 `netshare/android/`） |
| `tools/build-gaming-rpm.sh` | `opd2413-gaming` | 宿主机 / 本机 | `noarch` 游戏性能基座包（`tests/gaming-test.sh`） |
| `tools/build-stylus-rpm.sh` | `opd2413-stylus` | 宿主机 / 本机 | `noarch` 手写笔守护进程、`OPD Pen` Qt6 界面与托盘（`tests/stylus-test.py`） |
| `tools/build-sensors-rpm.sh` | `opd2413-sensors` | **平板原生（默认）** | 传 `--local` 退回宿主机 `arm64` 容器；需传入 `ERHAI_REPO` 读取 `rom-config.json` 对应的传感器 JSON |
| `tools/build-libcamera-rpm.sh` | `libcamera*` / `python3-libcamera` | **平板原生（默认）** | 下游覆写包；支持 `REUSE_BUILD=1` 复用编译树及 `--local` |
| `tools/build-camera-rpm.sh` | `opd2413-camera` | **平板原生（默认）** | 传 `--local` 退回宿主机 `arm64` 容器 |
| `tools/build-face-rpm.sh` | `opd2413-face` | **平板原生（默认）** | 传 `--local` 退回宿主机 `arm64` 容器（首次自动拉取并校验 ONNX 模型） |
| `tools/build-polkit-kde-rpm.sh` | `polkit-kde` | **平板原生（默认）** | 下游覆写包；在平板本机直接执行且无 `private/ssh.sh` 时自动走 `--local` |
| `tools/build-kscreenlocker-rpm.sh` | `kscreenlocker*` | **平板原生（默认）** | 下游覆写包；在平板本机直接执行且无 `private/ssh.sh` 时自动走 `--local` |
| `tools/build-libinput-rpm.sh` | `libinput*` | **平板原生（默认）** | 下游覆写包；在平板本机直接执行且无 `private/ssh.sh` 时自动走 `--local` |

> **注意**：`libcamera*`、`polkit-kde`、`kscreenlocker*`、`libinput*` 四个包属于对 Fedora 官方同名包的下游修补版本；日常执行 `dnf upgrade` 时若 Fedora 上游发布了更高版本号的新包，需关注是否被覆盖（见 [TECH-DEBT.md](TECH-DEBT.md) `#43`、`#45`）。

## 平板原生 ARM64 编译（用户态包）

共享辅助库 [../tools/tablet-build-common.sh](../tools/tablet-build-common.sh) 为用户态 `aarch64` 构建脚本提供统一调度，架构遵循“**宿主机管源码校验与产物归档，平板只做无状态原生算力节点**”：

1. **宿主机前置校验**：模型/源码压缩包/ROM 校准文件仍在宿主机完成 `sources.json` / `rom-config.json` 的 SHA-256 校验，再通过 `OPD_OS=fedora private/ssh.sh` 探活平板（确认架构为 `aarch64`，且电池电量 `>=15%` 或处于充电状态；不可达时直接报错并提示唤醒平板或改用 `--local`）。
2. **工作目录与闪存零磨损**：常规构建仅把最小必要上下文经 `tar` 流式传入平板 `/tmp/opd-build-*`（内存盘 `tmpfs`），脚本结束时通过 `EXIT` trap 自动清理，不写入长期文件；`build-libcamera-rpm.sh` 启用 `REUSE_BUILD=1` 时使用 `/var/tmp/opd-build-libcamera` 保留 `BUILD/` 增量树。
3. **防休眠与留核限流**：远端构建统一套用 `systemd-inhibit --what=idle:sleep` 防止长编过程中平板休眠断网；并行度在平板上动态取 `nproc - 1`（8 核 SM8750 上固定为 `-j7`），始终留出至少 1 核保障 KDE 前台流畅。
4. **环境隔离与镜像缓存**：
   - `build-face-rpm.sh`、`build-libcamera-rpm.sh`、`build-sensors-rpm.sh`、`build-polkit-kde-rpm.sh`、`build-kscreenlocker-rpm.sh`、`build-libinput-rpm.sh` 在平板 `podman` 内自动构建并复用持久化原生镜像 `localhost/opd2413-builder-<pkg>:fc45`（`dnf` 包缓存目录挂载于平板 `/var/tmp/opd2413-dnf-cache`），不往平板日常系统装一堆 `-devel` 头文件；其中 `libcamera` 镜像会按 `.spec` 中 `BuildRequires`/`BuildConflicts` 的哈希自动判别重建。
   - `build-camera-rpm.sh`（纯 Python + Qt/OpenCV/NumPy 应用）直接复用平板已装的运行库，仅在首次缺包时按需补齐 `rpm-build`/`python3-devel`/`desktop-file-utils`，随后数秒内即可完成原生 `rpmbuild` 与 `%check`。
5. **常用切换参数与环境变量**：
   ```sh
   # 默认平板原生编译（示例）
   tools/build-camera-rpm.sh 0.1 3
   REUSE_BUILD=1 tools/build-libcamera-rpm.sh 4

   # 首次装机或平板离线时回退宿主机 QEMU aarch64 固化镜像容器（--local 或环境变量）
   tools/build-camera-rpm.sh --local 0.1 3
   OPD_BUILD_TARGET=local tools/build-face-rpm.sh 0.1 14

   # 当上游依赖更新时，强制重建固化构建镜像（--rebuild-image 或 OPD_REBUILD_IMAGE=1）
   tools/build-libcamera-rpm.sh --rebuild-image 4
   ```

## 需要的输入

| 输入 | 来源 | 说明 |
|---|---|---|
| 内核构建产物 | `out/m3k/kernel-7.2.15-<N>.opd2413.tar.zst` | 由 Linux 7.2.15 + 补丁序列编译打包生成，见 [../kernel/README.md](../kernel/README.md) |
| 原厂与无线固件 | 本地固件目录（可传多个目录，按顺序查找） | 共 73 个文件，SHA-256 清单见 `packaging/opd2413-firmware/manifest.sha256`（含 OTA `modem`/`vendor`/`odm`/`dtbo` 提取物、WCN7860 固件、`vpu35_4v.mbn`、`cps8601_firmware.bin`） |
| 传感器 ROM 配置 | `<erhai>/packaging/sensors/rom` | 仅构建 `opd2413-sensors` 时需要，校验清单见 `packaging/opd2413-sensors/rom-config.json` |
| 设备与功能源码 | 本仓库 `device/`、`packaging/`、`netshare/`、`stylus/` | 第三方源码包/模型由对应 `build-*.sh` 按 `sources.json` 自动拉取并校验 |

宿主机需要 `rpm-build`、`podman`、`qemu-user-static`（仅 `--local` 跑 aarch64 容器及离线安装测试需要）、`qemu-system-aarch64`、`mtools`、`zstd`；交叉编译内核另需 `aarch64-linux-gnu-gcc`、`flex`、`bison`、`bc`、`pahole` 等。

## 构建

```sh
# 1. 核心 4 包（宿主机）
tools/build-kernel-rpm.sh   out/m3k/kernel-7.2.15-<N>.opd2413.tar.zst 7.2.15-<N>.opd2413 1
tools/build-firmware-rpm.sh 16.0.10.600 3 <固件目录1> [<固件目录2> ...]
tools/build-device-rpms.sh  0.1 18 opd2413-device
tools/build-device-rpms.sh  0.1 13 opd2413-audio
tools/collect-rpms.sh       # 汇总核心 4 包到 out/rpms/ 并生成 SHA256SUMS

# 2. 扩展包（按需构建，产物位于 out/rpmbuild/RPMS/{noarch,aarch64}/）
tools/build-netshare-rpm.sh 0.1 20
tools/build-gaming-rpm.sh   0.1 9
tools/build-stylus-rpm.sh   0.4 3
tools/build-sensors-rpm.sh  0.1 1 <onepluspad-2pro-mainline 路径>
tools/build-libcamera-rpm.sh 4
tools/build-camera-rpm.sh   0.1 3
tools/build-face-rpm.sh     0.1 14
tools/build-polkit-kde-rpm.sh 2
tools/build-kscreenlocker-rpm.sh 1
tools/build-libinput-rpm.sh 2
```

参数依次是版本与 release（下游覆写包如 `libcamera`/`polkit-kde`/`kscreenlocker`/`libinput` 传 `opdrel`）。规则：

- 改了 `device/` 下任何文件，对应 `opd2413-device` 或 `opd2413-audio` 的 release 加一。
- 内核每次重新构建都要递增 `7.2.15-<N>.opd2413` 的 `<N>`，不复用（模块 BTF 必须与同次内核配套，且版本号不能互为前缀）。
- 固件包的版本取原厂 OTA 的版本号。
- 重新构建核心 4 包之前先移走或删掉 `out/rpmbuild/RPMS` 里的旧版本包，`collect-rpms.sh` 要求每个核心包只有一份。

当前平板上已验收的完整软件包版本见 [STATUS.md](STATUS.md)“设备状态”一节（最新状态始终以 `STATUS.md` 为准）。

## 离线测试

核心启动链与打包测试：

```sh
tests/ufs-guard-test.sh                                   # 几秒

tests/package-install-test.sh out/rpms out/pkg-test       # 约 3–5 分钟（首次要下载依赖）

export ARMADA_REPO=<armada 仓库路径>
export UBOOT_QEMU=<armada>/output/opd2413-stage4/install1/uboot-qemu/build/u-boot-nodtb.bin
export GPT_DIR=<armada>/output/opd2413-stage4/install1/gpt-plan
export ABL_FDT=<备份目录>/fdt/runtime.dtb
tests/qemu-esp-boot.sh <esp-sda16.img 副本> out/pkg-test/esp out/qemu-test   # 约 6 分钟
```

各模块专项离线单元测试（改对应模块后执行）：

| 测试脚本 | 验证范围 |
|---|---|
| `tests/ufs-guard-test.sh` | Android 分区被置为只读，`ARMADA*` 三个分区保持可写 |
| `tests/package-install-test.sh` | 在干净的 Fedora 45 aarch64 容器中装核心 4 包后的 ESP 布局、启动条目、initramfs 设备固件齐全性、Fedora 内核被排除，以及缺固件时内核安装被拒绝 |
| `tests/qemu-esp-boot.sh` | 平板同款 U-Boot 读取“真实 ESP 副本 + 上一个测试产出的 Fedora 文件”，验证 systemd-boot 能启动 Fedora 条目的内核 |
| `tests/boot-select-test.py` | `boot-select` 与 `KSHIM.CHO` 记录读写与校验逻辑 |
| `tests/bt-audio-policy-test.sh` | 蓝牙耳机连接/断开防意外外放 WirePlumber 状态机与配置校验 |
| `tests/gaming-test.sh` | `opd2413-gaming` 脚本、sysctl/udev/tmpfiles 与性能档位切换逻辑 |
| `tests/netshare-daemon-test.py` / `tests/netshare-transfer-test.py` | `opd-netshare` 状态机、信道选择、热重连与协议交互 |
| `tests/stylus-test.py` | `opd2413-stylus` 守护进程、电量/吸附通知、侧键拦截与设置校验 |

注意：

- `package-install-test.sh` 的退出码才是结果，不要直接用管道接 `tail` 吞掉退出码。
- podman 的 aarch64 容器默认使用 `--network host`，以便宿主机有本地代理时容器内可直接连通。
- `qemu-esp-boot.sh` 会一直等到时限（默认 300 秒，`QEMU_DEADLINE` 可调），因为内核启动后不会返回；判据是 U-Boot 的 `ExitBootServices` 钩子是否触发，它证明引导链到内核 EFI stub 交接为止，不代替真机冷启动验收。
- `qemu-esp-boot.sh` 依赖的 U-Boot 二进制是 Armada 时期的产物，见 [TECH-DEBT.md](TECH-DEBT.md) `#13`。

改了 `device/`、任何 spec 或内核产物之后，先跑对应离线测试再往平板上装。
