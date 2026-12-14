# 实现进度

状态词：待调研、有源码线索、离线通过、真机启动、真机通过、真机失败。
"未开始"只用于还没动手的工作步骤。

## 唯一的下一步

**暂无未决阻塞。** `kernel-opd2413-7.2.15-55.opd2413`（含上游 `2466` `ath12k` `s2idle` 唤醒恢复国家码补丁）与 `opd2413-netshare-0.1-20.noarch` + Android APK `0.1.21` 已完成冷启动与 `s2idle` 休眠唤醒实机验收（`真机通过`），并已 `boot-select default` 固化为默认启动内核（保留 `-54`/`-53` 回退）。

## 最近进展

- 2026-12-14 `s2idle` 唤醒后 `opd-netshare` 全频段无法建连排查、双端升级部署与 `-55` 内核实机验收固化（`kernel-opd2413-7.2.15-55.opd2413` + `opd2413-netshare-0.1-20.noarch` + APK `0.1.21`，`真机通过`，见 [WORKLOG.md](WORKLOG.md#2026-12-14)）：通过平板 `boot -1`/`boot 0` 与手机 P2P ADB `dumpsys wifip2p`/`wifi` 交叉取证，排除手机侧故障并锁定平板 `s2idle` 唤醒后 `ath12k` 固件退回 `US` + 偶发 AP 建连异常；合入上游 `[PATCH v2]` [2466](../kernel/opd2413-7.2/patches/2466-wifi-ath12k-restore-country-code-during-resume.patch) 编出并部署 `-55` 内核（保留 `-54`/`-53` 回退，ESP `370M / 512M`、`KSHIM.CHO` 不变且 `1 extent`），同步部署手机 APK `0.1.21` 与平板 `opd2413-netshare-0.1-20.noarch`（`p2p_failed` 原因回传、`retry_reset` 保计数与全信道耗尽诊断快照，离线 `22/22` + `7/7` 通过）。冷启动进入 `7.2.15-55.opd2413` 并实测 8 s `s2idle` 休眠唤醒：唤醒瞬间直接保持 `alpha2=CN`（零 `alpha2=US` / 零 `6 GHz was enabled`），`opd-netshare` `< 1 s` 一次完成 `5220 MHz` 关联/DHCP 与 IPv4/IPv6 双栈建连（`ping -4`/`-6` 均 `2/2` `0%` 丢包），`running`、`0 failed`、`Enforcing` 零 AVC，并已 `boot-select default` 固化 `-55` 为默认内核。

- 2026-12-11 《艾尔登法环》（DX12）专项调优、实玩排障与 `opd2413-gaming-0.1-9.noarch` 升级（`真机启动`，见 [WORKLOG.md](WORKLOG.md#2026-12-11) 与 [GAMING-STEAM.md](GAMING-STEAM.md)）：升级 `opd2413-gaming-0.1-9`（新增 `MESA_SHADER_CACHE_MAX_SIZE=8G`、`PULSE_LATENCY_MSEC=60` 防高载音频变调/卡顿、`opd-game --no-smc`/`--dx12-opt`/`--fps-limit`/Wayland MangoHud 防护及 `opd-power profile gaming`），并排安装 `GE-Proton11-17-aarch64`（`FEX-2612-2` + `vkd3d-proton v3.2`，保留 `proton-cachyos-11.0-20261015-slr-arm64` 回退）；实玩排查定位 `gaming` 档封顶与 `PROTON_LOCAL_SHADER_CACHE=1` 弃用全局缓存后已修正并切回 `performance` 满血档 + `bypass --level 80`，全程 `running`、`0 failed`、`SELinux Enforcing` 零 AVC。
- 2026-12-11 合盖 `s2idle` 唤醒刷 `Read-error on swap-device` 排查与 UFS 唤醒恢复修复（`kernel-opd2413-7.2.15-54.opd2413`，`真机通过`，见 [WORKLOG.md](WORKLOG.md#2026-12-11)）：只读取证确认 `boot -1` 走的是 `s2idle`（`00:15:28`）而非 hibernate，唤醒后 `journald` 零日志落盘且 `vmlinuz` 唯一匹配穿透 `loglevel=3` 的 `<1>` 告警为 `mm/page_io.c` `Read-error on swap-device`，指向底层 UFS（`1d84000.ufs`）在 `spm_lvl=5` 唤醒复位偶发失败；源码定位到当前 `7.2.15` `drivers/ufs/core/ufshcd.c` 缺失上游 WLUN resume 失败恢复，合入 [2464](../kernel/opd2413-7.2/patches/2464-scsi-ufs-core-Schedule-EH-on-WLUN-resume-failure.patch)（Brian Kao，失败时将 `UFSHCD_STATE_ERROR` 置回 `UFSHCD_STATE_RESET` 并调度 `ufshcd_force_error_recovery()`，使恢复期 I/O 排队重试而非直接返 `DID_ERROR` 永久死盘）与 [2465](../kernel/opd2413-7.2/patches/2465-scsi-ufs-core-Skip-polling-unconfigured-MCQ-queues-i.patch)（Stanley Jhu，EH 跳过未重配 MCQ 队列轮询）。`-54` 已通过 `boot-select next` 冷启动并完成 7 轮 `s2idle`（含 `131 MiB` 活跃 Btrfs `/var/swap/swapfile` 与 `systemctl suspend`、全量 SHA-256 读回校验）实机验收，`0 failed`、`Enforcing` 零 AVC，并已 `boot-select default` 固化为默认内核。

- 2026-12-10 内置 UFS 4.0 I/O 调度器固化（`opd2413-device-0.1-18`，`真机通过`，见 [WORKLOG.md](WORKLOG.md#2026-12-10)）：排查发现 Fedora 默认 `60-block-scheduler.rules` 与内置 `1d84000.ufs`（9 队列 MCQ）开机探测竞态，致各 LUN 在 `[bfq]`/`[mq-deadline]` 间随机漂移。新增 `65-opd2413-ufs-scheduler.rules`（限定 `1d84000.ufs` 且 `rotational=0`）与 `50-opd2413-mm.conf` `w-` 兜底；冷启动实测 `sda`–`sdf` 全部自动为 `[mq-deadline]`、`rpm -V` 与 SELinux AVC 均零异常、`0 failed`。
- 2026-12-10 Firefox 网页触发整桌面定格根因定位与修复验收（`kernel-opd2413-7.2.15-53.opd2413` + `opd2413-device-0.1-17`，`真机通过`，见 [WORKLOG.md](WORKLOG.md#2026-12-10)）：临时 tracefs/kprobe 指针精确匹配锁定根因为 Firefox `Renderer`/`firefox:gdrv0` 在 `msm_ioctl_gem_submit()` 持 `dma_resv` 锁期间为 GEM 分配 shmem 页触发直接回收，重入 `msm_gem_shrinker_scan() → active_evict/active_purge → dma_resv_wait_timeout(40 ms × N)`，锁死 `gpu-worker`（`2.4–7.0 s`）及 `kswapd0` 等 12 个进程。合入上游 Rob Clark 补丁 [2463](../kernel/opd2413-7.2/patches/2463-drm-msm-gem-Add-modparam-to-disable-shrinker-blockin.patch)（`eviction_can_block`）并在 `50-opd2413-mm.conf` 置 `0`（保留非阻塞空闲 GEM 回收）；冷启动重压实测（`pgscan_direct = 162 万` 页、`allocstall = 11,330` 次）下 `gpu-worker` 最长 `D` 降至 `0.125 s`、KWin `memory PSI = 0 ms`、零卡死、零日志报错，并已 `boot-select default` 固化 `-53` 为默认启动内核。
**2026-12-08 `opd-netshare` 手机端绕过 Clash / Tailscale 独立内核直通通道与 VPN 切换保活（`opd2413-netshare-0.1-19.noarch` + Android APK `0.1.20`，`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：已锁定并根治手机开启/切换 Clash ↔ Tailscale 时 `netd` 对控制连接触发 `SOCK_DESTROY` 拆链以及 `box4KernelSU`（`pref 2024` + `mangle`/`nat` UDP/53）劫持问题。[helper.sh](../netshare/android/app/src/main/assets/helper.sh) 升级为 `pref 50/51` + 独立 `table 2413` + `pref 52` 零黑洞原子切换、全 POSIX `case` 消除 Toybox `grep \b` 报错，并将 IPv4/IPv6 `opdlink_*` 旁路/转发/NAT 链置顶 `#1` 与提供零写快路径 `ensure-top`；[NetShareService.java](../netshare/android/app/src/main/java/local/opd2413/netshare/NetShareService.java) 新增 `TRANSPORT_VPN` 回调防抖置顶、P2P 活跃期 30 s 巡检及控制连接 4 阶退避原地热重连；[opd-netshare-daemon](../netshare/linux/opd-netshare-daemon) 新增 `6.0 s` 控制连接热重连宽限窗保留 `p2p0` 会话。离线验证（`daemon-test` 19/19、`transfer-test` 7/7、POSIX `case` 自测）全通过；真机装机后，实测 `ensure-top` `changed=1`/`0`、模拟 `box4` 4 条劫持探针全部 `0` 包与 `tun0` 零增长（IPv4/IPv6/HTTPS/直连 UDP 53 全通）及 `ss -t -K` 强杀 `:24130` 后 `1.4 s` 内原地热重连且全程 `ping 7/7 0%` 丢包、`running`、`Enforcing` 零新增 AVC。下一步：暂无未决阻塞，后续按需提交本轮改动或继续其他外设/体验优化。**
- 2026-12-08 无线耳机连接与断开防意外外放优化（`opd2413-audio-0.1-13.noarch`，`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：已定位现网意外外放根因（`mpris-pause.lua` 仅靠精确 `match-pid` 暂停、漏掉无 MPRIS 游戏/容器流与多进程分离场景；`mute-on-bluetooth-playback-removed` 默认 `false` 且内置脚本仅在 `running` 态移除时触发；`rescan.lua` 2 s 延迟可被新流取消；连接时已选扬声器会阻止新耳机自动成为默认输出）。已新增纯状态机 [opd2413-bt-policy-core.lua](../device/audio/wireplumber/opd2413-bt-policy-core.lua)、WirePlumber 事件挂钩 [bt-audio-policy.lua](../device/audio/wireplumber/bt-audio-policy.lua) 与配置 [60-opd2413-bt-audio.conf](../device/audio/wireplumber/60-opd2413-bt-audio.conf)，经 [bt-audio-policy-test.sh](../tests/bt-audio-policy-test.sh) 12/12 离线单测、Lua 语法及 WirePlumber 配置解析校验通过并构建 `opd2413-audio-0.1-13.noarch.rpm`（SHA-256 `e58504cebd0488c0ab8cb026a0ed6ea2f574d7c47cf591b6ceda10fcf86f0299`）；装机升级并重启 `wireplumber.service` 后经两轮 OPPO 无线耳机实机连接/断开验收，内置扬声器自动静音（`[MUTED]`）、`wireplumber` 零报错、`opd-netshare` 不受影响、`running`、`Enforcing` 零新增 AVC。
- 2026-12-08 扫脸解锁使用一段时间后相机报 `Device or resource busy` 排查与双层根治（`opd2413-face-0.1-14` + `libcamera-0.7.2-5.fc45.opd2413.4`，`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：实机取证锁定两层叠加根因：（1）`opd2413-faced` 在 `cam.stop()` 后未排空 `cm.get_ready_requests()`（`python3-libcamera` 的 `queue_request()` 为每个请求额外加引用，仅 `get_ready_requests()` 会 `dec_ref()`），导致 `CameraManager` 线程从首次扫脸起永久驻留；（2）`libcamera` `SimpleCameraData::setupLinks()` 依赖过期的用户态 `MEDIA_LNK_FL_ENABLED` 缓存，跨进程（如 `droidloom`/相机应用）切换过后置摄像头（`msm_csiphy4 -> msm_csid0`）后跳过禁用冲突链路，导致前置 `msm_csiphy5 -> msm_csid0` 永久 `-EBUSY`。已修复 [opd2413-faced.py](../packaging/opd2413-face/src/opd2413-faced.py)（排空请求并在子栈帧退出后 `gc.collect()`）并新增 `libcamera` 补丁 [0110](../packaging/opd2413-libcamera/patches/0110-pipeline-simple-always-apply-media-link-state-in-set.patch)（同步修复 [build-face-rpm.sh](../tools/build-face-rpm.sh) `--local` 挂载范围）；装机并重启 `opd2413-face.service`/`wireplumber` 后，实测「前摄扫脸 → 独立进程 `cam` 抓后摄切换 `/dev/media0` 至 `msm_csiphy4 -> msm_csid0` → 再次前摄扫脸」两次均立即匹配（`0.644` / `0.649`），`CameraManager` 线程每次扫脸后均彻底退出，journal 零错误、`running`、`Enforcing` 零 AVC。
- 2026-12-05 一加官方智能手写笔（OPN2405 / `OPD Pen`）全链路适配与上游仓库迁移登记（`kernel-opd2413-7.2.15-52.opd2413` + `opd2413-firmware-16.0.10.600-3` + `opd2413-stylus-0.4-3`，`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：已登记上游内核迁至 `https://github.com/yzddmr6/linux-sm8750`（`linux-sm8750-erhai` 已归档）；内核 `7.2.15-52`（`2457`–`2462` + `m4-stylus.config`）、固件 `16.0.10.600-3`（含 `cps8601_firmware.bin` `0x011e`）与 `opd2413-stylus-0.4-3`（14/14 离线单测通过）已完成冷启动与真机全链路验收——CPS8601 磁吸充电（`~7.98 V` / `pen_soc=100`）/吸附取下通知、`NT36536` `16384` 级压感/±`60°` 倾角/统一 `libinput Group` 防误触、OPN2405（`OnePlus Pencil`）1 秒自动 BLE 配对与 GATT/UPower 电量、实体侧键 `KEY_F21` 独占拦截自定义（`/dev/uinput` + 用户态命令）、`OPD Pen` Qt6 实时感应监控界面及 KDE 原生 `Active`/`Passive` 硬件托盘均实机通过（SELinux `Enforcing` 零 AVC），并已通过 `/usr/libexec/opd2413/boot-select default fedora-7.2.15-52.opd2413.conf` 将 `-52` 固化为默认启动内核（保留 `-51` 与 `-50` 作回退）。
- 2026-12-05 Firefox 并发/动画网页数秒定格排查与 2+3 持久化/内核竞态修复（`opd2413-device-0.1-16` + `kernel-opd2413-7.2.15-51.opd2413`，`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：实机取证锁定主因为 `THP defrag=madvise` 下 `order-9 = 0` 触发同步整理/直接回收风暴并波及 `kwin_wayland` 主线程 `D` 状态（无硬件光标平面）与 `49 MiB` 换出，叠加内核缺失 `hw_done` 排序导致 `Atomic commit failed: EBUSY`。已构建并部署 `opd2413-device-0.1-16`（THP `defrag=never`、`watermark_scale_factor=150`、`page-cluster=0`、KWin `MemorySwapMax=0`、`zram0 lz4`）与 `kernel-opd2413-7.2.15-51`（补丁 [2456](../kernel/opd2413-7.2/patches/2456-drm-msm-signal-hw_done-before-sending-the-page-flip-.patch)，已卸最旧 `-45` 保留 `-50`/`-49`）。冷启动后复核 `uname -r = 7.2.15-51.opd2413`、`defrag=[never]`、`zram0 [lz4]`、KWin `memory.swap.max=0`/`VmSwap=0`、`EBUSY=0`、`running`、`0 failed`、`Enforcing` 零 AVC，并已执行 `boot-select default fedora-7.2.15-51.opd2413.conf` 固化为默认启动内核（`KSHIM.CHO` 保持 `1 extent` 且 SHA-256 不变）。
- 2026-12-04 Pogo 键盘触摸板双指滚动偶发退化为单指光标移动排查修复（`libinput-1.32.0-1.fc45.opd2413.2`，`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：通过实机 25 s `evdev` + `libinput debug-events` 同步取证锁定根因为触控板固件 `TP_A_13` 对 `slot 0` 存在 ~`50–113 ms`/`1.0–4.2 mm` 起步死区，导致双指上滑时 `slot 1` 先越过静止 `slot 0` `>= 4 mm` 而触发 `libinput` 虚假拇指抑制（`Ep#32`：`THUMB_STATE_SUPPRESSED`）。已新增补丁 [0002](../packaging/opd2413-libinput/patches/0002-touchpad-avoid-false-thumb-suppression-on-OPD2413-sl.patch) 并安装 `libinput-1.32.0-1.fc45.opd2413.2.aarch64.rpm`（SHA-256 `2370dd22...`），重启后核验 `kwin_wayland` 已加载新版 `libinput.so.10.13.0`、`running`、`0 failed`、`Enforcing` 零 AVC，用户实测双指滚动正常。
- 2026-11-25 绿联 Type-C 扩展坞（USB 3.2 Gen 2 + HDMI 2.0 + PD 供电）全链路适配与 `kernel-opd2413-7.2.15-49.opd2413`（`2442`–`2454`）实机验收及收尾完成（`真机通过`）：已固化 `fedora-7.2.15-49.opd2413.conf` 为默认启动内核（保留 `-45` 作回退），卸载中间版 `-48` 释放 ESP 回 `247M / 512M`（`KSHIM.CHO` 保持 `1 extent found` 且 SHA-256 不变）。下一步：暂无未决阻塞，待用户按需决定是否提交本轮补丁与文档变更，或继续其他外设/体验优化。
- 2026-11-25 绿联 Type-C 扩展坞适配收尾（`7.2.15-49.opd2413`，`真机通过`，见 [WORKLOG.md](WORKLOG.md) 与 [kernel/PATCHES.md](../kernel/PATCHES.md)）：通过 `2442`（UCSI 不在 Alt Mode 下覆写 Mux）、`2443`–`2452`（erhai QMP Combo PHY 与 DP PHY/时钟/HPD/AUX 重试系列修复）、`2453`（消除 `on_stream()` 冗余二次重训并支持 USB-C 外带 HPD 重试）及 `2454`（降频后同步真实链路能力、重算 `bpp` 并异步触发 `DRM_MODE_LINK_STATUS_BAD` 重协商），彻底解决 USB 2.x 降速/掉线、桌面卡死、插充电器后 HDMI 永久黑屏及降频带宽溢出扭曲问题；实测稳定跑通 USB 3.2（`10000M`）+ 读卡器（`5000M`）+ `4K@60Hz`（2-lane HBR3 `810000`）与插拔充电器无影响，`running`、`0 failed`、`Enforcing` 零 AVC。
- 2026-11-25 已完成无外接屏熄屏无法唤醒根治并按用户决定对 `TECH-DEBT #47` 双屏长熄屏收尾归档：默认稳定基线收敛在 `7.2.15-45.opd2413`（`2440` DP 插入态单引用 + `2441` 非 eDP DP 3 s `autosuspend`，`真机通过`，保留 `-35` 作回退，见 [WORKLOG.md](WORKLOG.md) 与 [TECH-DEBT.md](TECH-DEBT.md) `#47`）。实验构建 `7.2.15-46.opd2413`（`2442`–`2449`）在双屏短熄屏及外接 `DP-1` 正常但 `16–18 s` 长熄屏仅 1 轮恢复（`真机失败`），已撤回补丁归档至 `private/display-dpms-grey-20261122/patches-shelved/` 并卸载其 RPM（ESP 恢复至 `247M / 512M`，`KSHIM.CHO` 保持 `1 extent found`），仓库补丁树已与 `7.2.15-45` 严格对齐。
- 2026-11-25 `7.2.15-46.opd2413` 双屏验收与收尾（`真机失败`，已归档撤回，见 [WORKLOG.md](WORKLOG.md)）：`2442`–`2449`（在 `DPMS off` 末尾 `pclk0/1` 关前复位 `CTL`）使 10 轮压测内核 `0` 报错、短熄屏与 `DP-1` 正常，但 `16–18 s` 长熄屏内置屏仅 1 轮恢复其余仍背光黑屏；按用户决定不再深挖 `#47`，补丁已归档并回退源码树至 `-45`（`2441`）。
- 2026-11-25 第一步最小修复内核 `7.2.15-45.opd2413`（`2440` DP 插入态单引用平衡 + `2441` 非 eDP DP 3 s `autosuspend`）已通过实机热插拔与单屏 5/5 轮 DPMS 验收并固化为默认启动项（`真机通过`，保留 `-35` 作回退，见 [WORKLOG.md](WORKLOG.md)）：拔出外接 DP 3 s 后 `af54000.displayport-controller` 自动恢复 `suspended`（零泄漏），不重启单屏熄屏每次 `MDSS GDSC` 均正常掉电（`+2709..+2732 ms`）、用户目视 5/5 正常，`KSHIM.CHO` 保持 `1 extent found` 且 SHA-256 不变。
- 2026-11-24 已按用户决定中止 `TECH-DEBT #47` 实验并全面回退至稳定基线 `7.2.15-35.opd2413`：`7.2.15-44.opd2413` 启动即出现内置屏花屏、外接屏蓝屏（`真机失败`，见 [WORKLOG.md](WORKLOG.md)），已校验并设 `boot-select default fedora-7.2.15-35.opd2413.conf`、卸载 `kernel-opd2413-7.2.15-44.opd2413` 与 `-43`（ESP 恢复为 `124M / 512M`，`KSHIM.CHO` 保持 `1 extent found`），同时将补丁树撤回至 `7.2.15-35`（`2439`）并把 `#47` 归档搁置在 [TECH-DEBT.md](TECH-DEBT.md)。
- 2026-11-24 `7.2.15-44.opd2413` 实机验证（`真机失败`，已卸载回退，见 [WORKLOG.md](WORKLOG.md)）：`msm_atomic_commit_tail()` 提前 `drm_atomic_helper_commit_modeset_enables()` 至 `commit_planes()` 之前导致重启即内置屏花屏、外接 `DP-1` 蓝屏；实验日志与 `2440`–`2447` 补丁已归档至 `private/display-dpms-grey-20261122/`。
- 2026-11-24 `7.2.15-43.opd2413` 实机双屏测试与定位（`真机失败`，见 [WORKLOG.md](WORKLOG.md)）：`2447` 成功使 `-43` 全程 10 轮 `0` 欠载、`0` devcoredump、`intf_1/2[0x1c4]==0`；Rounds 1–2（`4s`）正常，Round 3（`16s`）及随后 Rounds 4–10 出现 `DSI-1` 有背光黑屏（阶段 3 在线 `60 -> 120 Hz` 切换及测后切刷新率可恢复）；`dpu43_dual_after.txt` 确认因旧 `2446` 在 `commit_planes()` 之后复位 `CTL_0` 造成 `sspp_8` 卡在 `0x0d0=0x0c80, 0x0f4=0x10030, 0x0f8=0`。
- 2026-11-24 `7.2.15-43.opd2413` 离线构建与装机准备完成（`离线通过`，见 [WORKLOG.md](WORKLOG.md)）：逆序清理 `2448`–`2459` 后通过 `KCFLAGS="-Werror"`、`.BTF`、`vermagic` 与 `-35` 逐字节一致 DTB 校验；已卸载 `-42`、安装 `-43` 并核验 `BLS options` 与 `-41` 一致、`KSHIM.CHO` 不变且保持 `1 extent found`。
- 2026-11-24 `7.2.15-42.opd2413` 双屏混合测试与 `s2idle` 回归分析（`真机失败`，见 [WORKLOG.md](WORKLOG.md)）：`-42` 引入的 `2447`（现已归档）成功将长熄屏重连首帧带宽从 `0 KB/s` 恢复为 `7.81 GB/s`，使全部 4 轮 `16–18 s` 长熄屏双屏 4/4 均恢复；但同批来自 `erhai/v0.7` 的 `2448`–`2459` 令 `af54000.displayport-controller` 在 4 s 短熄屏唤醒约 1 s 后 DP 脉冲突发期间并发执行 `msm_dp_pm_runtime_suspend()` 导致活跃 120 Hz `DSI-1` 欠载黑屏（`0/5`，`intf_1/2[0x1c4]=0x0a00`、`sspp_8[0x0d0]=0x0c80`），且 `2449` 破坏 `88e8000.phy` 导致 `s2idle` 唤醒超时 `-110` 与 `clk_branch_toggle` WARNING。
- 2026-11-23 `7.2.15-41.opd2413` 双屏压测（9/9 4 s 短熄屏 `真机通过`，第 10 轮 15 s 长熄屏 `真机失败`，见 [WORKLOG.md](WORKLOG.md)）：`2446` 修复了 `-37`/`-40` 在 `MDSS GDSC` 保电态下 `DSI-1` 短熄屏复亮卡死问题（4 s 短熄屏 9/9 + 在线 `120/60/30 Hz` 全正常），但第 10 轮 15 s 长熄屏外接 DP 待机脉冲拆面后重连首帧触发 `new_perf.bw_ctl = 0`（已由 `2447` 修复）。
- 2026-11-23 `-40` 双屏 `真机失败` 取证与 `7.2.15-41.opd2413` 离线校验通过（`离线通过`，见 [WORKLOG.md](WORKLOG.md) 与 [TECH-DEBT.md](TECH-DEBT.md) `#36`/`#47`）：`-40` 在双屏下达成 `0` 内核报错、`DP-1` 正常出图与 `nt36536` 14 次成功重载，但 `DSI-1` 先在 `dpu40_dual_after.txt`/`dpu40_enable_only.txt` 停摆黑屏（`sspp_8[0xd0]=0`/`0xc80`、`vbif[0x20c]=0x30`），且在未挂起情况下执行 `120 -> 60 -> 120 Hz` 后转入全屏竖向彩色花屏（`dpu40_rainbow_now.txt`，`ctl_0[0x804]=0x00070007`、`dce_0_0/0_1` 与 `intf_1/2` 相关锁存为 0）；确认 `msm_atomic_commit_tail()` 中 `commit_planes()` 早于 `commit_modeset_enables()` 后，新版 `2446` 将去重 `hw_ctl` 复位迁至 `dpu_encoder_virt_atomic_enable()`（仅针对非命令型 `INTF_DSI` 且 `!old_crtc_state || !old_crtc_state->active`，在 `dsi_mgr_bridge_pre_enable()` 启动 `pclk0/1` 后、`ops.enable` 前复位）并经 `dpu_crtc_reprogram_blend()` 重放混音器/活跃管道配置；`-Werror`、`.BTF`、`vermagic` 与 `-39` 逐字节一致 DTB 校验均通过。
- 2026-11-23 `7.2.15-40.opd2413` 原初根因收敛与离线打包通过（见 [WORKLOG.md](WORKLOG.md)，后续上机证明在 `dpu_crtc_atomic_begin()` 复位时序过早）：全量比对 `dpu_120_good.txt` 与 `dpu37_dual_bad.txt` 证实 `-37` 灰屏卡在 `ctl_0[0x804]=0x6`（正常 `0x7`）导致 `sspp_8=0xc80`。
- 2026-11-23 `7.2.15-39.opd2413` 双屏 DPMS 实机复验（单屏 `真机通过`，双屏 **`真机失败`**，见 [WORKLOG.md](WORKLOG.md) 与 [TECH-DEBT.md](TECH-DEBT.md) `#36`/`#47`）：（1）此前在单屏模式下 `-39`（`2440`–`2445` SM8750 绑定双路 DSI 黄金同步 + 扩展版 `2414`）已通过 **10/10 轮**自动化 `120 Hz` DPMS + **4/4 次** `60/30/60/120 Hz` 切换 + **5 轮**用户手动长短熄屏并设为默认内核；（2）晚间外接 4K DP 显示器（`DP-1` `3840x2160@60 Hz` + `DSI-1` `3392x2400@120 Hz`）实测：阶段 1 双屏在线切换 `120 -> 60 -> 30 -> 60 Hz` 正常（`#12`–`#14` 固件重载正常），但阶段 2 第 1 轮 `DPMS off (4s) -> on (8s)` 即**彻底失败**——`DPMS off` 期间 `af54000.displayport-controller` 保持 `active` 使 `MDSS GDSC` 挂起增量为 `0 ms`（命中扩展版 `2414` `skip_vid_trigger = true`），复亮瞬间 `dsi1` 即报 `dsi1 cmd dma timeout`（`ctrl=000001f7 status0=00024003 dln0=00098888`，`ff 20 failed: -110`）致 `panel_prepare` 失败、`lcd_vsp`/`lcd_vsn`/`vreg_l12b_1p8` 停在 `disabled`（内置屏全黑无背光），且同时波及外接 `DP-1`（`vblank timeout: 21300`、复亮纯蓝屏）及 `LUTDMA` 错误；用户拔掉外接屏并经 `s2idle` 唤醒复位 `MDSS GDSC` 后恢复画面。证伪了“扩展 `2414` 在 `DPMS off` 跳过 `trigger_flush/start` 即可兼容双屏保电态”的假设。
- 2026-11-22 Type-C 4-lane DP 下 USB 2.0（KVM 键鼠/Hub）与 USB 3.2 Gen 2 双面 10 Gbps 真机通过（`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：外接 4K KVM 显示器时定位到 `wcd939x-usbss.c` 在 `TYPEC_DP_STATE_C`/`E`（4-lane DP）下未置位 `enable_usb = true` 导致切入 DP 瞬间物理断开 D+/D- 开关、下游 TI Hub 报 `-71` 掉线，新增补丁 [2438](../kernel/opd2413-7.2/patches/2438-usb-typec-mux-wcd939x-usbss-keep-USB2-DP-DM-enabled-.patch) 后 KVM 键鼠与显示器输入源切换提示均恢复正常；进一步以 RTL9210 NVMe 硬盘盒正反插实测并全量 diff `/sys/kernel/debug/gpio`，定位到板级 DTS `pmic-glink` 缺失 `orientation-gpios`（`tlmm 61`，与 SM8750 MTP/QRD 一致为 `GPIO_ACTIVE_HIGH`：`HIGH=REVERSE`、`LOW=NORMAL`），新增补丁 [2439](../kernel/opd2413-7.2/patches/2439-arm64-dts-qcom-sm8750-oneplus-pad2pro-add-pmic-glink.patch) 构建部署 `kernel-opd2413-7.2.15-35.opd2413` 并实测 `orientation=normal` 与 `orientation=reverse` 双面均稳定握手 `Bus 002` `10000M`（`SuperSpeed Plus Gen 2x1`），已固化 `default fedora-7.2.15-35.opd2413.conf`（保留 `-32` 作回退，卸载实验版 `-34`；`running`、`0 failed`、`Enforcing` 零 AVC，`KSHIM.CHO` 保持 `1 extent`，ESP `247M / 512M`）。
- 2026-11-20 `#39`（启动偶发黑屏自动重启）已在 `7.2.15-32.opd2413`（补丁 `2437`）彻底根治并通过 20/20 轮压测及 2 次冷启动复核（`真机通过`）。
- 2026-11-20 `#39` 启动偶发黑屏自动重启根因定位、修复与全量验收通过（`真机通过`，见 [WORKLOG.md](WORKLOG.md) 与 [TECH-DEBT.md](TECH-DEBT.md)）：通过 `ramoops` 与 `soccp-diag` 埋点精准捕获 `000095`/`000098`/`000101` 现场，锁定硬复位发生在 `0.36 s` `qcom_scm_pas_init_image(51)` 内部——因板级 DTS 遗漏原厂 `splash_region@fc800000`（`0x2b00000`），内核把 32 MiB 全局 CMA 放在 `0xfcc00000..0xfebfffff` 与仍在 144 Hz 扫描输出的 bootloader 显存（`0xfc800000..0xfe70dfff`）重叠 27 MiB，TZ 对 CMA 元数据页开启 XPU 保护瞬间被 DPU DMA（或活跃 `efifb`）扫到即触发硬件 XPU 违规整机复位。新增最小 DTS 补丁 [2437](../kernel/opd2413-7.2/patches/2437-arm64-dts-qcom-sm8750-oneplus-pad2pro-reserve-bootlo.patch) 并构建部署纯净版 `kernel-opd2413-7.2.15-32.opd2413`（卸最旧 `-29`，保留 `-31`/`-30` 两级回退），实测 `cma` 退至 `0xf0c00000`、`adsp-rpc-remote-heap` 退至 `0xf2c00000`，此前 100% 必现死循环的 `console=tty0 loglevel=7 ignore_loglevel initcall_debug` 首次即过（`43.5 s`），`video=efifb:off loglevel=7 ignore_loglevel` 连跑 **20/20 零异常**（`39.6–41.0 s`，中位数 `40.0 s`），已固化 `default fedora-7.2.15-32.opd2413.conf` 并经标准生产参数重启全检及用户 **2 次冷启动复核通过**（`running`、`0 failed`、`Enforcing` 零 AVC、`KSHIM.CHO` 保持 `1 extent`）。
- 2026-11-19 阶段 1–2 及阶段 3 游戏主链路真机通过（`真机通过`）：《黑暗之魂 3》在 `PROTON_DISABLE_HIDRAW=1 FEX_SMCCHECKS=none opd-game --mangohud fastest %command%` 下稳定 60 FPS，Zaviya `MangoHud v0.8.4` 正常输出 Adreno 830 温度/频率，`opd2413-gaming-0.1-7` 重启持久化复核通过。
- 2026-11-19 阶段 2 真机打通（`真机通过`）与阶段 3 Adreno `MangoHud v0.8.4` 部署（`真机启动`，见 [GAMING-STEAM.md](GAMING-STEAM.md) 与 [WORKLOG.md](WORKLOG.md)）：依次根治 KRunner 拉起卡死（`steamerrorreporter` 缺 `+x` 致进程内同步阻塞上传崩溃转储 → 非阻塞桩，窗口 1.0 s 弹出）、任务栏/托盘图标与游戏快捷方式（提取官方 7 档 PNG + `steam.desktop` + 安装 Fedora `libappindicator` 激活 Plasma SNI 托盘 + `opd2413-gaming` 新增 `/usr/bin/steam`）、着色器卡 0% 与启动秒退（自动补齐 ZIP 解压缺失 `+x` 的 28 个二进制：`steam-launch-wrapper`/`reaper`/`fossilize_replay`/`gameoverlayui`）、Steam 性能面板无显示（补全 Valve 漏写的 `steamoverlay_arm64.json`）及退出弹窗（`ulimit -c 0` + 用户级 `opd-drkonqi-filter` 仅静默 Wine 进程）；通过 60 s CSV 诊断出 `uclamp=512` 顶 `4089 MHz` 45 s 撞 `96°C` 与 `vm.swappiness=150` 致 `zram` 抢核，升级 `opd2413-gaming-0.1-7`（`vm.swappiness=60`、`uclamp=320`、`FEX_PROFILESTATS=0`、`fastest` 零 TSO、`opd-power profile sustained` `policy6<=3.51 GHz` + GPU `443..1100 MHz`），关闭黑魂 3 `Auto-detectBestRenderingSettings`，并经 [tools/gaming/build-mangohud-adreno.sh](../tools/gaming/build-mangohud-adreno.sh) 容器原生编译部署 Zaviya `MangoHud v0.8.4` 实测读出 `gpu_temp=40°C`/`gpu_core_clock=443 MHz` 与 `drm-engine-gpu` 计数。
- 2026-11-19 阶段 2 Steam ARM64 + ARM64EC Proton + FEX-Emu 实机部署与冒烟通过（`真机启动`，见 [GAMING-STEAM.md](GAMING-STEAM.md) 与 [WORKLOG.md](WORKLOG.md)）：已固化 `fedora-7.2.15-31.opd2413.conf` 为默认项（`KSHIM.CHO` 前后一致且 `1 extent`）；装入 Fedora 官方 `fex-emu 2604`/`fex-emu-rootfs-fedora`/`fex-emu-thunks`/`gamescope 3.16.31`/`mangohud 0.8.3`/`gamemode 1.8.2`，升级 `opd2413-gaming-0.1-4.noarch` 以 `zz-opd2413-FEX-x86{,_64}.conf` 排在 `binfmt_misc` LIFO 最高顺位并验证 `default.erofs` 内置 x86_64 Turnip（Mesa 26.2.2）直通 `Adreno (TM) 830`；部署 Valve 官方 `steam_client_linuxarm64`（34 包 SHA-256 校验通过）、隔离作用域 `webhelper_acquire` Vulkan 层与 `proton-cachyos-11.0-20261015-slr-arm64`（实测 `ntsync: up and running.`、`ARM64EC_OK`）；`opd-game --gamescope --res 1696x1200 --fps 60 --mangohud -- vkcube --c 120` 冒烟通过，且 `steam-arm64` 成功拉起并识别 `Adreno (TM) 830 (MesaTurnip 26.2.6, 11.7 GB VRAM)`，全程 `Enforcing` 零 AVC。
- 2026-11-19 Steam 与大型 3D 游戏适配立项及阶段 1（1A + 1B）全量真机通过（`真机通过`，见 [GAMING-STEAM.md](GAMING-STEAM.md) 与 [WORKLOG.md](WORKLOG.md)）：完成现网 `7.2.15-30.opd2413` 只读基线核对（确认 Oryon `MIDR_EL1` `0x514f0014`/`0x513f0014` 已自动命中内核现有 `ssbd_sigreturn`，`/dev/ntsync` `0666`、`uclamp`、`zram0 8G zstd`、UFS MCQ、Adreno 830 `1100 MHz` OPP 与 `qcom-battmgr-bat` 充电阈值均已就绪，且 Fedora 45 仓库自带 `fex-emu 2604`、`gamescope 3.16.31`、`mangohud 0.8.3`、`gamemode 1.8.2`）；装入 `opd2413-gaming-0.1-1.noarch` 与 `kernel-opd2413-7.2.15-31.opd2413`（仅增 `CONFIG_CPU_IDLE_GOV_TEO=y`，已卸旧回退 `-28`）并经重启复核：`uname -r = 7.2.15-31.opd2413`、`CPUIDLE: teo`、`3d00000.gpu/polling_interval=16 ms`、`sched_util_clamp_min_rt_default=64`、`vm.swappiness=150`、`vm.dirty_bytes=536870912`、`net.core.rmem_max=33554432`、`WINE_D3D_CONFIG=renderer=vulkan`、PipeWire `clock.min-quantum=1024`、`running`、`0 failed`、`Enforcing` 零 AVC，Wi-Fi/蓝牙/扬声器/GPU/人脸/合盖全正常（待固化 `-31` 为默认项）。
- 2026-11-17 Polkit 授权弹窗显式“开始人脸识别”确认机制实机验收通过（`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：为 `opd2413-faced`（[opd2413-faced.py](../packaging/opd2413-face/src/opd2413-faced.py)）与 [pam_opd2413_face.c](../packaging/opd2413-face/src/pam_opd2413_face.c) 新增 `polkit-1` 默认拦截与 `SetPolkitArmed`/`IsPolkitArmed` 单次放行门控，并新增下游补丁包 [packaging/opd2413-polkit-kde](../packaging/opd2413-polkit-kde/polkit-kde.spec) 在授权弹窗增加 `Start Face Recognition` 按钮（弹窗出现后保持密码输入就绪、不自动扫脸，点击按钮后再重启 PAM 会话触发人脸识别并完成授权；锁屏与终端 `sudo` 保持原样）。装入 `opd2413-face-0.1-12.fc45.aarch64` 与 `polkit-kde-6.8.3-1.fc45.opd2413.1.aarch64` 并重启服务后，实测 `pkexec id` 弹窗等待 9 秒未自动扫脸，点击按钮后 `pam_opd2413_face` 正常认证返回 `uid=0(root)`，随后 `IsPolkitArmed` 自动复位为 `false`，`Enforcing` 零新增 AVC、`0 failed`。
- 2026-11-17 Pogo 键盘触摸板专项排查、修复、固件审计、真机验收与设为默认启动项通过（`真机通过`，见 [WORKLOG.md](WORKLOG.md)）：对 ColorOS 16（`private/touchpad-20261117/coloros/`）只读反汇编及真机 `evdev` 采样（`evdev.jsonl` 2,326 条事件）定位到三项根因：（1）`oneplus-pogo-keyboard.c` 未上报 `slot[0] & BIT(0)` 手指/手掌置信位（缺失 `ABS_MT_TOOL_TYPE`/`MT_TOOL_PALM`）且在每 1 s `0x2f` 保活心跳无条件调用 `pogo_kb_release_touches()` 截断触点，同时叠加软件 DWT 与默认 `180 ms/1.3 mm` 偏严轻击阈值；（2）MCU 固件 `KA030_B_1.2.0_TP_A_13` 内部硬编码约 `160 ms` 按键下行触控板抑制，反汇编审计 `oplus_bsp_pogo_keyboard.ko`、`libpogo_keyboard.so`、`dtbo_b` 与 `AccessoryFramework.apk` 确认 UART 协议无调节 DWT/防误触阈值的命令、ColorOS `super` 亦不带 `POGOPIN_KB.bin` 且串口 DFU 仅有只写无回读并带 Nordic 签名校验（[TECH-DEBT.md](TECH-DEBT.md) `#46`）；（3）ColorOS `libinput.so` / `ScalingFilterInterpreter` 使用 4 段速度增益曲线 + `7.85433054` 物理缩放。已完成内核补丁 [2436](../kernel/opd2413-7.2/patches/2436-Input-oneplus-pogo-keyboard-report-palm-and-fix-touchpad.patch)（`kernel-opd2413-7.2.15-30.opd2413.aarch64.rpm`）与下游 `libinput` 包（[libinput.spec](../packaging/opd2413-libinput/libinput.spec)，`libinput-1.32.0-1.fc45.opd2413.1.aarch64.rpm`）并通过离线自测与真机重启验证：`uname -r = 7.2.15-30.opd2413`、`running`、`0 failed`、`Enforcing`、`0 avc: denied`、`event6` `ABS=2e0800000000003`、KWin D-Bus `disableWhileTyping=false` / `pointerAccelerationProfileAdaptive=true` / `tapToClick=true`；用户实测轻击与拖拽明显改善，按住 `Ctrl` 越过 `1 s`（掌不压边）后单指轻击可正常打开新标签页，证实主机侧无误杀；随后经用户确认执行 `boot-select default fedora-7.2.15-30.opd2413.conf`，`loader.conf`、`boot-select status`（`loader_default = booted_entry = fedora-7.2.15-30.opd2413.conf`，`pending_next: null`）与 `KSHIM.CHO` 前后一致（`1 extent`）全部核验通过。
- 2026-11-15 `7.2.15-28.opd2413` 根因修复与上机验证通过（见 [WORKLOG.md](WORKLOG.md)）：对 `-27` 首次冷启动卡死提取 `boot -1` 与反汇编，定位到 `sound/soc/qcom/qdsp6/q6dsp-lpass-clocks.c` 在 `dev_set_drvdata()` 前即通过 `devm_of_clk_add_hw_provider()` 公开时钟，并发探针的 `va_macro` 在 `clk_q6dsp_prepare()` 读取 `NULL + 0x348`（`struct q6dsp_cc.desc`）触发 Oops 并带 `clk_prepare_lock` 死锁；新增补丁 `2434` 将 `dev_set_drvdata()` 提前至时钟注册之前（`-F0` 合入、`pkg-test28` 通过）。卸 `-27`（保留 `-26` 为默认回退）并装 `-28` 后，经 `tools/tablet-reboot.py --entry fedora-7.2.15-28.opd2413.conf` `59 s` 上线：`uname -r = 7.2.15-28.opd2413`、`running`、`0 failed`、SELinux `Enforcing`、`0 AVC`、`dmesg` 零 Oops/`0x348`/`adsp` 崩溃、`aplay -l`/`opd2413-sensors-*`/`bluetooth`/`opd-netshare`/`Adreno 830`、`DPMS off/on` 断电复核与 5 s `s2idle` 均正常。
- 2026-11-15 功耗与续航 Batch 3（`7.2.15-27.opd2413`）真机通过（见 [WORKLOG.md](WORKLOG.md)；`-27` 因无 `2434` 出现冷启动竞态卡死，已由 `-28` 取代并卸载）：`2431`（erhai `5930568b2`）、`2432`（erhai `8ebec9278` 刷新上下文）与 `2433`（回退 `1411`）严格合入 7.2.15；将 `-26` 设默认回退并卸 `-25` 后装机，`-27` 一次性冷启动上线后完成 3 次 `kscreen-doctor --dpms off/on` 校验（灭屏 `lcd_vsp`/`lcd_vsn`/`vreg_l12b_1p8` 全部 `disabled`/`users=0`、亮屏重新下载 `nt36536` 固件且无 DSI/DPU/KTZ 报错）、30 s 拔线 `rtcwake -m mem -s 30`（`pm_wakeup_irq=242` `pm8xxx_rtc_alarm`、`cxsd`/`ddr` `30.87 s`、`aosd=0`）、用户目视确认画面与触控正常，并实测仅 `DPMS off` 即可使电池放电由 `~530–593 mA`（`2.33–2.60 W`）降至 `~113–135 mA`（`0.50–0.59 W`），`TECH-DEBT.md` `#19` 已解除。
- 2026-11-15 功耗与续航 Batch 2（`7.2.15-26.opd2413`）真机通过（见 [WORKLOG.md](WORKLOG.md)）：`2425`–`2430`（`c5590c6a0`、`81aafa28f`、`39636e8c3`+`f12f2ab7a`、`870167fad`、`627372bef`、`a1576b156`）+ `m3-3-power.config`（`CONFIG_HOTPLUG_PCI_PCIE=y`）严格合入 7.2.15；将 `-25` 设默认回退并卸 `-24` 后装机，仅调整 `-26` 启动条目 `options` 去掉 `fw_devlink.sync_state=timeout`/`pcie_ports=compat` 并添加 `mem_sleep_default=s2idle`，`58 s` 一次性上线：`/sys/power/mem_sleep` 为 `[s2idle] deep`、`pciehp`/`pcie_pme`/`aer` 就绪，30 s `rtcwake -m mem -s 30` 睡满无误唤醒、`cxsd`/`ddr` 各塌陷 `31.08 s`（`Count +3`）、`ddr_stats` 印证 DDR 不再锁死 `4224 MHz`、唤醒重连 Wi-Fi/蓝牙/GPU 全正常。
- 2026-11-15 功耗与续航 Batch 1（`7.2.15-25.opd2413`）真机通过（见 [WORKLOG.md](WORKLOG.md)）：`2418`–`2424`（`62ed205f1..6f237b23c`、`1055cf6dc`、`39919af08`）按 `-F0` 严格合入 7.2.15；卸掉 `-23` 后安装 `-25`（保留 `-24` 作回退默认项），在 `-25` 启动条目去掉 `fw_devlink.sync_state=timeout` 后一次性引导 `66 s` 上线：`3d37000.gmu` 绑定 `adreno_gmu`、全系统无 `waiting_for_supplier != 0`、`gpu_cc_cx_gdsc`/`gx_clkctl_gx_gdsc`/`gmxc`/`gfx` 空闲塌陷 `off-0`、`llcc_mc` 中 `3d00000.gpu` 在 active 下投票清为 `0/0`、`eglinfo`（Adreno 830）与 5 s `s2idle` 短休眠唤醒正常；`TECH-DEBT.md` `#34` 已标记实机验证可移除，待最终同步 `/etc/kernel/cmdline` 与默认条目后完全关闭。
- 2026-11-15 `opd2413-netshare 0.1-8` + Android APK 图标统一与 Wayland 窗口图标修复已完成装机与主要实测（见 [WORKLOG.md](WORKLOG.md)）：桌面与手机统一采用重采样且无透明白边的 `icon.png`（hicolor `48/64/128/256`、`tray_{black,green,yellow}.png` `128×128` 分别降噪压缩至 `2.5–37K` / `4.2–7.1K`；Android 5 档 `mipmap` + `432×432` 自适应前景 `6.0K` + 108dp `ic_launcher_monochrome` + 24dp 六边形通知/磁贴单色矢量 `ic_opd_share.xml`）。平板 `opd-netshare-tray` 新增 `app.setDesktopFileName("opd-netshare")` 与多尺寸 `setWindowIcon()`，`WAYLAND_DEBUG=client` 实测 `StatusDialog` 打开时向 KWin 发送 `xdg_toplevel.set_app_id("opd-netshare")` 及 `xdg_toplevel_icon_manager_v1.set_icon`（4 档 `wl_buffer`）；Qt 会话探针四态加载（`connected` `g=2124`）及 D-Bus SNI 实时切换 `idle`/`off`（`0.40x` 透明度）/`advertising`（`y=2034`）均通过（`connected` 实时 SNI 切换待手机亮屏建连时一并目视确认）；手机端 `opd-netshare.apk`（`90K`）已 `adb install -r` 覆盖升级且 `NetShareService` 前台通知正常。
- 2026-11-15 `kernel-opd2413-7.2.15-24.opd2413` 设默认启动并冷启动复查通过（见 [WORKLOG.md](WORKLOG.md)）：执行 `/usr/libexec/opd2413/boot-select default fedora-7.2.15-24.opd2413.conf` 并插电 `systemctl poweroff` 冷启动，`46.3 s` 后无干预回到 `7.2.15-24.opd2413`（`running`、`0 failed`、SELinux `Enforcing`、`0 AVC`、`country CN`、`opd-netshare` `Mode: auto`/`State: idle`，`7.2.15-23` 保留作回退入口）。
- 2026-11-15 `opd2413-netshare 0.1-7` + Android 伴侣端联调修复真机通过（见 [WORKLOG.md](WORKLOG.md)）：针对手机忘记蓝牙重配对并断开平板 Wi-Fi 后无法共享的问题，修复平板 `opd-netshare-daemon` 在 `hci0` 掉电/重配对后未监听 `Adapter1.Powered` / `Device1.Paired` 及未校验 `LEAdvertisement1` `ActiveInstances` 导致广播静默丢失、以及手机 `ACTION_BOND_STATE_CHANGED`（`BOND_BONDED`）未清冷却重扫的缺陷；同时新增 `last_wlp_5g_freq` 断网信道记忆、`failed_freqs` 冷却与基于手机 `sta_freq` 的同会话 `peer_sta_freq` 跨频段选频（配合伴侣端 `failCount < 5` 与 `14_000L` ms 等待）。真机实测 `bluetoothctl power off` 与 `rfkill` 自愈建连（`CURL_HTTP=200`）、`mode auto` 断开 `wlp1s0` 沿用 `5240 MHz` 建连（`1200.9 MBit/s`、`CURL_T28=200`/`CURL_T44=200`）并无 `#41` 超时平滑重连、断网强制 `5745 MHz` 起播时识别 `sta_freq=5240` 同会话切换至 `5240 MHz`（`CURL_CASEC=200`），且 WirePlumber `Audio Sink`/`Handsfree` 隔离回归通过（`5240 -> 2462 MHz` 跳过冲突 5 GHz 信道已由离线单测验证；另实证手机深休眠 `Dozing` 受 ColorOS `OplusProxyWakeLock` / `OplusHansManager` 节流，需亮屏唤醒触发）。
- 2026-11-15 `opd2413-netshare 0.1-5` 蓝牙音频角色隔离真机通过（见 [WORKLOG.md](WORKLOG.md)）：通过 `50-opd2413-bt-roles.conf` 将 WirePlumber `monitor.bluez.properties` 的 `bluez5.roles` 设为 `[ a2dp_source bap_source hfp_ag hsp_ag ]`；重启 `wireplumber` 无解析报错，`hci0` 广播不再包含 `Audio Sink`（`0000110b`）与 `Handsfree`（`0000111e`）而保留 `Audio Source` / `Handsfree Audio Gateway`；手机在 `5240 MHz / 80 MHz` 保持连接超过 `25 s` 且通过 `p2p0` 访网（`HTTP/1.1 200 OK`）期间，平板 `bluetoothd` 无 `/sep2/fd0` 与 AVRCP 接入、`wpctl` 无蓝牙节点，手机 `A2dpService`/`HeadsetService` 保持断开、`STREAM_MUSIC` 停留在 `speaker(2)`；切回 `auto` 双端清理正常（另附带确认手机深夜 `nightDeepDoze|LcdOff` 会冻结 `local.opd2413.netshare`，唤醒屏幕后即刻自动配对）。
- 2026-11-15 `7.2.15-24` + `opd2413-netshare 0.1-4` 5 GHz AP 端到端实测完成（见 [WORKLOG.md](WORKLOG.md)）：`iw reg get` 开机及断网期均稳态为 `country CN: DFS-FCC`（`global` 与 `phy#0`）；`mode force` 下与手机配对建成 `5240 MHz / 80 MHz`（对称 `1080.6 MBit/s HE-MCS 10 NSS 2`，`tx retries: 0`），经手机转发公网 `ping`/`HTTPS 200` 及直连 TCP 上传 `725.36 Mbps` / 下载 `783.33 Mbps` 均通过，切回 `auto` 双端清理零残留；无上行断网下可于 `5745 MHz (80 MHz)` 拉起 `p2p0`，同时暴露了 `p2p0` 占 `5745 MHz` 时 `wlp1s0` 连回异频 `5240 MHz` 路由器会在 9 ms 内认证超时的硬件并发局限（`#41`）。
- 2026-11-14 跨设备自动网络共享阶段 3（`opd2413-netshare-0.1-3.noarch` + Android Companion `opd-netshare.apk`）真机验收通过：完成蓝牙 RFCOMM Profile SDP 信道补全（`"Channel": GLib.Variant("q", 22)`）与硬件过滤 `PendingIntent` BLE 扫描 / `464XLAT` 路由识别修复，实测 `mode force`、`auto` 断网自动触发与恢复释放、`wlan0 <-> 5G 蜂窝`（`rmnet_data3`）在线无缝切换及连接态 `systemctl restart opd-netshare.service` 双端清理均通过；2026-11-15 用户确认手机开启允许后台后已可正常使用（[TECH-DEBT.md](TECH-DEBT.md) `#40` 已缓解，免手动设置所需的 `CompanionDeviceManager` 按需接续）。
- 2026-11-14 开机灰闪（`#9`）调查与 `2415`–`2417` 补丁已写入 `kernel/opd2413-7.2/patches/`（`-F0` 严格合入）与 [WORKLOG.md](WORKLOG.md)。
- 2026-11-13 `7.2.15-12.opd2413`（含 `2408`–`2410`）：先经 `2408`+`2409` 实现 Pogo 键盘在 `s2idle` 下通过 `gpio3` 4 簇脉冲过滤按任意键唤醒并屏蔽 10.001 s 脉冲与 22.659 s 电池上报拍频碰撞；再通过 erhai `b30d759d3`（`2410`：`LLCC_ISLAND1` 改用 `res_ways = 0x7fffffff`）修复自 `7.2.15-6`（`2401`）引入的冷启动 30–60 s 内进 `s2idle` 在 `PM: suspend-to-idle` 后触发 `PS_HOLD` 硬件复位的问题。
- 待续与长尾候选（详见下面 `M4` 与 [TECH-DEBT.md](TECH-DEBT.md)）：
  - **显示**：#20（60/30 Hz）、#35（Night Light DSPP）与 #9（开机灰闪）已相继解除；余下 `#39`（冷启动选入口后偶发黑屏自动重启）、`#36`（`2414` 寄存器级根因与无缝 VFP 切换）、`#37`（快速切换触控 `-112`）与 `#19`（熄屏断电）。
  - **系统/电源**：#34 合入 erhai GMU 绑定（`6f237b23c` 等）消除 `fw_devlink.sync_state=timeout`；M3.2b PPS 快充缺 PPS 充电器搁置；PMIC RTC 在早先硬件复位后停在 `2026-10-17` 且平板 `chronyc` 解析到代理保留地址未同步（`Not synchronised`）。
  - **外设与回馈**：USB 3 双向、DP 外接与音频；向 erhai 回馈修复前先问用户。
- 测试新内核用 `tools/tablet-reboot.py --entry …`；装新内核前先 `boot-select default <当前条目>`。拔线调试时每次重启后都要重新起 `opd2413-debug-inhibit`。

M3.4a 视频硬解 2026-11-12 真机通过：固件 `opd2413-firmware-16.0.10.600-2`（加 `vpu35_4v.mbn`），GStreamer 硬解 H.264/HEVC，Showtime 为默认播放器，VP9 软解（设备包 0.1-13）。
M3.4c 传感器 2026-11-12 真机通过：`opd2413-sensors-0.1-1`（hexagonrpcd + libssc + SSC 版 iio-sensor-proxy，registry 已导入），自动旋转、环境光、指南针、陀螺仪可用。
M3.5 麦克风、M3.6 键盘 2026-11-12 真机通过：默认内核 `7.2.15-10.opd2413`，设备包 0.1-11，音频包 0.1-12。
M3.4b 摄像头 2026-11-12 真机通过：`7.2.15-5.opd2413`，前后摄预览、拍照、录像；无自动对焦、无调校。
M3.2b PPS：`7.2.15-4` 起驱动加载、电荷泵探测、`pps_enable=Y`，快充本身待测。

M3.3 2026-11-12 真机通过：s2idle 可用（设备包 0.1-9/0.1-10，`MemorySleepMode=s2idle`），用户在 KDE 里把电源键、合盖设为睡眠；
启动参数去掉三个 `*_ignore_unused`、加 `fw_devlink.sync_state=timeout` 后，挂起时 CX 塌陷、DDR 自刷新约 98 %（插着 USB）。
另修了 `boot-select` 的一个错误：之前写入 loader.conf 的精确条目名不带 `.conf`，systemd-boot 匹配不上、退回最新条目。

M3 第 2 项 M3.2a 2026-11-12 真机通过：`7.2.15-3.opd2413`（erhai v0.7.2 的 battmgr 整文件）是默认内核；快充充电器上固定 9 V PD，电流符号正确，冷启动复查通过。
M3 第 1 项蓝牙 2026-11-12 真机通过：`7.2.15-2.opd2413`（erhai `5fbc7cbd1` + RFCOMM TTY、BNEP）是默认内核，用户用音箱和耳机实测正常，冷启动复查通过。
M3 第 0 步（内核基线 7.2.6 → 7.2.15）2026-11-12 真机通过：`7.2.15-1.opd2413` 是默认内核，冷启动复查通过，用户确认画面、触控、键盘和触控板、
声音、亮度、熄屏亮屏正常（WORKLOG"20:55 起"）。`boot-select next` 加自动恢复也已真机通过（[BOOT-CONTROL.md](BOOT-CONTROL.md)）。
M3 顺序：~~蓝牙~~ → ~~电池与充电（9 V）~~ → 休眠与按键 → 传感器/摄像头/硬解（[M3-FEATURES.md](M3-FEATURES.md)）。
7.3 基线暂停，改为 M6（[M3-KERNEL.md](M3-KERNEL.md) 顶部有暂停时的状态）。发现和修复可以回馈 erhai，每次提交前先问。

M2 剩下的被动观察项：开机提示音毛刺再出现时当场取证；空闲自动熄屏能否恢复。

## 当前阻塞

没有全局阻塞。默认启动内核已固化为已验收的 `7.2.15-55.opd2413`（保留 `7.2.15-54.opd2413` 与 `7.2.15-53.opd2413` 作回退，已卸 `-52`），ESP 为 `370M / 512M`（`143M` 空闲）。Fedora 45 KDE 正常运行。

已知的坑：

- 一次性启动的测试内核如果在挂上根分区之前就复位，会一直重复启动它：在 kShimC 菜单选 "Fedora boot menu"，再在 systemd-boot 里选正常内核。
- 用 ramoops 取证时：长按电源会丢记录；不是每种复位都保内存。
- 没有网络和画面时先**短按**电源键，用户态活着就会正常关机，journal 完整。（现在 KDE 里电源键设成了睡眠，短按会挂起而不是关机。）
- **没插电时 `systemctl poweroff` 不会自动开机**，要人按电源键；冷启动验证前先确认插着电。
- 改了 `/etc/modprobe.d` 要重新生成 initramfs（`kernel-install add <版本> /lib/modules/<版本>/vmlinuz`），否则 initramfs 里加载的模块还用旧参数。

## 接手时先做这几件事

1. 读本文件；需要了解启动链和安装过程时读 [ARCHITECTURE.md](ARCHITECTURE.md) 和 [M1-INSTALL.md](M1-INSTALL.md)。
2. 平板默认就进 Fedora（kShimC 菜单里的 "Fedora" 项，`boot-select status` 可查）。重启测试用 `tools/tablet-reboot.py`。SSH：`OPD_OS=fedora private/ssh.sh`，
   拷文件 `OPD_OS=fedora private/scp.sh`；IP 变了设 `OPD_HOST`，或在局域网里扫 22 端口找。
3. 改了 `device/` 或任何 spec，按 [BUILD.md](BUILD.md) 重新构建、跑离线测试，再拷到平板用 `dnf install ./*.rpm` 装。
4. 关机会自动重新开机（插着电时）。需要冷启动验证时可以直接经 SSH `systemctl poweroff`，约 40 秒后回来。

## 设备状态（2026-12-14）

- 12-14 已冷启动运行默认内核 `7.2.15-55.opd2413` + `opd2413-device-0.1-18` + `opd2413-netshare-0.1-20`（手机 APK `0.1.21`），冷启动与 `s2idle` 休眠唤醒保持 `CN` 调控域 + `opd-netshare` 双栈自动重连均`真机通过`，`0 failed`、SELinux `Enforcing` 零 AVC，已 `boot-select default` 固化 `-55`。
- systemd-boot：`kshim_remembered: "Fedora"`，`booted_entry = "fedora-7.2.15-55.opd2413.conf"`，`loader_default = "fedora-7.2.15-55.opd2413.conf"`，`pending_next: null`；平板当前已装条目保留 `fedora-7.2.15-53.opd2413`、`fedora-7.2.15-54.opd2413` 与 `fedora-7.2.15-55.opd2413`（`-52` 已卸载）。
  ESP `/dev/sda16` 总计 512M、已用 370M、空闲 143M（73 %）。固定路径 `/dtbs/qcom/sm8750-oneplus-pad2pro.dtb` 为 7.2.15 构建产出，`KSHIM.CHO` 保持 `1 extent found` 且写前后 SHA-256 一致（`5ff00a9b...`）。
- `boot_b` = `07bf1b53…`（fedora1：菜单 ColorOS / Fedora / Fedora boot menu，倒计时 10 s，默认项仍是 ColorOS）；KSHIM.CHO 记住 Fedora。
  上一版 `492f2cdf…` 的整分区回读在主机 `private/bootflow-20261111/boot_b-readonly.img`。
- 软件包：内核 `kernel-opd2413-7.2.15-55.opd2413`（当前运行 / 默认，`真机通过`）、`kernel-opd2413-7.2.15-54.opd2413`（回退）与 `kernel-opd2413-7.2.15-53.opd2413`（回退），以及 `opd2413-stylus-0.4-3`（含 `stylus-daemon`、`stylus-notifier`、`opd-stylus`、`OPD Pen` Qt6 监控界面及 KDE 原生托盘）、`opd2413-firmware-16.0.10.600-3`、`opd2413-gaming-0.1-9`、`libinput-1.32.0-1.fc45.opd2413.2`、`opd2413-device-0.1-18`（固化 `THP defrag=never`、`msm.eviction_can_block=0`、内置 UFS `mq-deadline`、`watermark_scale_factor=150`、`page-cluster=0`、KWin `MemorySwapMax=0` 与 `zram0 lz4`）、`opd2413-audio-0.1-13`、`opd2413-sensors-0.1-1`、`opd2413-netshare-0.1-20`（手机伴侣 APK `0.1.21`）、`libcamera{,-ipa,-tools}-0.7.2-5.fc45.opd2413.4`、`python3-libcamera-0.7.2-5.fc45.opd2413.4`、`opd2413-camera-0.1-3`、`opd2413-face-0.1-14`、`polkit-kde-6.8.3-1.fc45.opd2413.2`、`kscreenlocker-6.8.3-1.fc45.opd2413.1`、`wireless-regdb-2026.09.03-1.fc45`、`showtime`（registry 在 `/var/lib/opd2413/sensors`），另装有 Fedora 官方 `fex-emu 2604`、`fex-emu-rootfs-fedora`、`fex-emu-thunks`、`gamescope 3.16.31`、`mangohud 0.8.3`、`gamemode 1.8.2`。`rpm -ivh --nosignature` 不受 `installonly_limit=2` 自动淘汰。
  内核 3（`7.2.6-3`）08:45 经用户同意卸载，它的包仍在主机 `out/rpms/`。
- 7.3 测试内核、"M3 test" 和 "Log capture" 两个条目、ESP 上的 `opd2413-bootlog/` 已于 11-11 23:29 删除。
- `/etc/modprobe.d/opd2413-pps.conf` 已删除（11-12）。`/etc/kernel/tries` 已删除。
- `/var/lib/opd2413-pstore/` 下有 9 个按计数器命名的记录目录（`000001`–`000009`，含本次根因取证 `000009`）；本次无调试冷启动 `/sys/fs/pstore/` 为空。
- SELinux enforcing，firewalld 运行中（public 区）。sshd 只允许密钥登录；2026-11-12 起 firewalld 不再对所有来源开放 ssh，只放行家里局域网的 /24 网段和 IPv6 链路本地（rich rule，已持久化）。
  换网络后 SSH 进不来时，在平板上用 `firewall-cmd --zone=public --list-rich-rules` 查、按新网段改。
- 自动登录到 `colin`，自动锁屏已关；KDE 空闲熄屏已恢复默认。当前可切换 `120 / 60 / 30 Hz`，`~colin/.config/kwinrc` 中 `[NightColor] Active=true`、`[Plugins] nightlightEnabled=true`。
- 系统时钟：2026-11-16 已在 `/etc/chrony.conf` 配置直连可达的国内 NTP 源（`ntp.aliyun.com`、`ntp1.aliyun.com`、`ntp.tencent.com`、`time2.cloud.tencent.com`），`chronyc tracking` 已恢复 `Normal` 同步（`Leap status: Normal`，4 源 `Reach=17`）。
- sda17（`ARMADA_BOOT`）：未挂载、clean；保留旧 `/boot` 文件和 `opd2413-bootlog/` 下 11-11 的采集日志（都已取回主机）。
  16:36 的整分区备份在主机。分区表、Android 各分区未改动。
- 2026-11-12 清理：`/var/tmp/opd2413/`（约 948 MB 实验备份、安装包副本、录音，证据已在主机 `private/`）和旧的 pstore 记录目录已删除；pstore 记录改为只保留最新 20 份（设备包 0.1-14）。

## 主机上的产物（都在忽略目录里，不进仓库）

| 路径 | 内容 |
|---|---|
| `out/rpms/` | 四个软件包和 `SHA256SUMS`（内核 3 和设备包 0.1-5，比平板上的旧；现用的在 `out/rpmbuild/RPMS/`） |
| `out/old-rpms/` | 以前的内核包（1、2、opd1、diag1、diag2），2 是平板上的回退内核 |
| `out/pkg-test/`、`out/qemu-test/` | 两个离线测试的证据 |
| `private/esp-20261110/esp-sda16.img` | ESP 整分区备份（含 `KSHIM.CHO`） |
| `out/kernel-tree/` | kern2 源码树的副本 + 1411/1412 + `fedora-netfilter-lsm.config`，见 kernel/README.md |
| `private/display-*` | 黑屏排查的证据和抓取脚本（含 `private/display-nightlight-20261112/` 夜灯触发 `ctl_0` 卡死黑屏与 `dspp_pcc` 残留的寄存器快照） |
| `private/bootlogs/` | `tools/bootlog/fetch-bootlogs.py` 每次取回的日志（pstore、sda17 采集文件、内核 journal） |
| `private/m3-exp12-20261111/`、`m3-exp13-…`、`m3-exp14-…` | 第 12–14 次的脚本和记录；第 13 次的含 7.3 启动的完整 journal |
| `out/m3k/` | 7.2.15 源码树（git，分支 `series3`，可由 `tools/kernel/apply-armada-series.sh` 重现）、`build.sh`、构建和测试日志 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-1.opd2413.aarch64.rpm` | 平板上的默认内核 |
| `private/m3k-install-20261111/` | 7.2.15 装机和冷启动复查的证据 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-2.opd2413.aarch64.rpm` | 平板上的默认内核（M3.1 蓝牙）；`out/m3k/rpms2/`、`pkg-test2/` 是它的离线测试 |
| `private/m3-bt-20261112/` | M3.1 蓝牙的对照、安装、用户实测和冷启动证据 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-3.opd2413.aarch64.rpm` | 平板上的默认内核（M3.2a）；`out/m3k/rpms3/`、`pkg-test3/` 是它的离线测试 |
| `private/m3-batt-20261112/` | M3.2a 的安装、读数、拔插采样和冷启动证据 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-4.opd2413.aarch64.rpm` | 平板上的默认内核（M3.2b PPS）；`out/m3k/rpms4/`、`pkg-test4/` 是它的离线测试 |
| `private/m3-pps-20261112/` | M3.2b 的安装、挂起、冷启动证据 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-5.opd2413.aarch64.rpm` | 平板上的默认内核（M3.4b 摄像头）；`out/m3k/rpms5/`、`pkg-test5/` 是它的离线测试 |
| `private/m3-cam-20261112/` | M3.4b 的安装、相机抓帧统计、麦克风测试 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-10.opd2413.aarch64.rpm` | M3.5 麦克风、M3.6 基础键位内核；`out/rpmbuild/RPMS/noarch/opd2413-device-0.1-14`、`opd2413-audio-0.1-13` |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-11.opd2413.aarch64.rpm` | M3.6 键盘唤醒内核（`2408`–`2409`，不含 `2410`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-12.opd2413.aarch64.rpm` | 当前默认内核（合入 `2410` 修复冷启动早休眠 `PS_HOLD` 复位）；`out/m3k/pkg-test12/` 是它的容器安装校验 |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-18.opd2413.aarch64.rpm` | 旧测试内核（`2411`–`2413`，手动切 60 Hz 时复现 `CTL_0` 卡死，已从平板卸载） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-22.opd2413.aarch64.rpm` | 上一版内核，现保留为平板回退条目（`2411`–`2414`，`SHA256: 139a520f...`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-23.opd2413.aarch64.rpm` | 上一版内核，现保留为平板回退条目（合入 `2415`–`2417` 解除开机灰闪，`SHA256: cbfdd4108e0278b2ea426fc158a994587716e1e17ade72bda77dfc2c2c67deb8`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-24.opd2413.aarch64.rpm` | 历史内核（`m3-wifi-reg.config` 5 GHz AP 调控域支持；`SHA256: a8e0dc41...`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-29.opd2413.aarch64.rpm` | 上一版内核（保留为主回退条目；含 `2418`–`2434` 及 `2435` 修复后摄 `cn3927` 物理 AF，同步存档于 `out/m3k/rpms29/`；`out/m3k/pkg-test29/`、`out/camera-verify/` 为离线与实拍证据；`SHA256: 0acbb9b0...`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-30.opd2413.aarch64.rpm` | 历史内核（合入 `2436` 上报 Pogo 触摸板 `ABS_MT_TOOL_TYPE` 并修复心跳截断；`42M`，`SHA256: d5e2b9bc...`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-35.opd2413.aarch64.rpm` | 上一版稳定内核，现保留为平板回退条目（含 `2437` 启动 CMA 防冲突、`2438` 4-lane DP USB2 KVM 与 `2439` USB3 正反双向 10 Gbps；`SHA256: d0dd099e...`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-39.opd2413.aarch64.rpm` | 当前默认内核（合入 `2440`–`2445` 与扩展版 `2414`；单屏验收通过，双屏 DPMS 失败；`SHA256: a02b867e...`） |
| `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-40.opd2413.aarch64.rpm` | 候选修复内核（恢复 `2414` 仅在线 modeset + 新增 `2446` 在 `dpu_crtc_atomic_begin()` 对 `0 -> 1` 激活 CRTC 复位 `hw_ctl`；`离线通过`，待用户确认装机双屏验证；`SHA256: b307201c...`） |
| `out/rpmbuild/RPMS/aarch64/libinput-1.32.0-1.fc45.opd2413.2.aarch64.rpm` | 下游重编 `libinput`（`packaging/opd2413-libinput/`；`ModelOnePlusOPD2413Touchpad=1` 在 `opd2413.1` 基础上新增补丁 `0002` 修复 `TP_A_13` slot 0 起步死区导致的双指滚动虚假拇指抑制；`256K`，`SHA256: 2370dd22...`，`真机通过`） |
| `private/touchpad-20261204/` | 2026-12-04 实机 25 s 双指滚动偶发单指移动复现取证（`evdev.jsonl` 7,116 条事件、`libinput.log` 1,628 行及 `init.json`） |
| `private/touchpad-20261117/` | ColorOS 16 `oplus_bsp_pogo_keyboard.ko` / `libpogo_keyboard.so` / `dtbo_b` / `AccessoryFramework.apk` 只读反汇编取证及真机 `evdev.jsonl`（2,326 条事件） |
| `private/m3-kbdwake-20261113/` | 2026-11-13 Pogo 键盘唤醒排查、4 簇过滤验证、`ramoops-000009-s2idle.txt` 及 `7.2.15-12` 两次冷启动验收日志 |
| `out/rpmbuild/RPMS/aarch64/opd2413-sensors-0.1-1.aarch64.rpm`、`out/sensors/` | 传感器包及其源码包、构建日志 |
| `private/sensors-persist-20261102/` | 从 persist 备份导出的传感器 registry（本机数据） |
| `private/m3-sensors-20261112/` | 传感器安装、读数、挂起证据 |
| `private/m3-mic-20261112/` | 麦克风排查全过程：录音统计、寄存器转储、实验 DTB、坏录音样本 |
| `out/m3-rpm5/` | 诊断内核 `7.3.3-5.opd2413` 的构建脚本和日志（编译完成，19:50 在打包前中止，没有包） |
| `out/rpmbuild/RPMS/noarch/opd2413-device-0.1-13.noarch.rpm` | 平板上现在装的设备包（0.1-9 起允许 s2idle，0.1-10 修 boot-select 的条目 id，0.1-11 加键盘 hwdb，0.1-13 VP9 走软解） |
| `out/rpmbuild/RPMS/noarch/opd2413-firmware-16.0.10.600-2.noarch.rpm` | 平板上的固件包（加 Iris 固件） |
| `out/rpmbuild/RPMS/noarch/opd2413-netshare-0.1-8.noarch.rpm`、`out/netshare/opd-netshare.apk` | 跨设备自动网络共享平板端 RPM（`99K`，含 `0.1-4` 80 MHz/`CN`/SCC、 `0.1-5` WirePlumber BT Sink/HF 隔离、`0.1-6`/`0.1-7` BT 断电/重配对自愈、`0.1-8` Wayland `setDesktopFileName`/多尺寸 `hicolor` 应用图标与 4 态 `128×128` 托盘图标）与 Android 伴侣 APK（`90K`，v3 签名，含自适应/单色桌面图标及 24dp 六边形通知/磁贴矢量） |
| `out/rpmbuild/RPMS/aarch64/libcamera*-0.7.2-5.fc45.opd2413.3.aarch64.rpm` | `libcamera` SoftISP / LSC / AF 与 Stage 1 调校/视角修复 RPM 产物（含 `0101`–`0107` 及调校更新） |
| `out/rpmbuild/RPMS/aarch64/opd2413-camera-0.1-3.fc45.aarch64.rpm` | ZSL 多帧 RAW10 HDR+ 相机 CLI（`opd-camera-cli`）与 Qt6 Wayland GUI（`opd-camera`）RPM（含自动亮度/肤色保护鲜艳度、后摄 AF 控制、原生 MP4 录像与前摄预览/拍照/录像镜像一致） |
| `out/rpmbuild/RPMS/aarch64/opd2413-face-0.1-10.fc45.aarch64.rpm` | 原生人脸识别守护进程、PAM、锁屏覆盖与 GUI 录入向导 RPM |
| `out/video/`、`private/m3-video-20261112/` | 视频测试片源、解码记录 |
| `private/cam-stage1-20261115/` | Stage 1 / Stage 2 HDR+ 相机前后摄真机对比样张与量化指标证据 |
| `private/m3-sleep-20261112/` | M3.3 的 pm_test、s2idle、按键挂起证据 |
| `private/ssh.sh`、`private/scp.sh` | 连平板的 SSH / scp 包装（`OPD_OS=fedora` 用 Fedora 的地址和主机密钥） |
| `private/install.env` | 用户给的初始密码 |

## 里程碑

| 里程碑 | 目标 | 状态 |
|---|---|---|
| M0 | 立项：决定、仓库、架构和进度文档 | 完成（2026-11-10） |
| M1 | Fedora 45 KDE 用现有 7.2.6 内核从机内启动，功能与 Armada 持平，然后取代 Armada | 完成（2026-11-11） |
| M2 | 运行中面板重新打开黑屏（已修）；标准化：SELinux、防火墙、每条目 DTB、内核升级和回滚流程（[KERNEL-UPDATE.md](KERNEL-UPDATE.md)）都已完成；开机提示音毛刺待再现 | 基本完成 |
| M3 | 在 7.2 内核（基线 7.2.15）上逐项合入 erhai 的功能：蓝牙、电池与充电、休眠与按键、传感器、摄像头、视频硬解（[M3-FEATURES.md](M3-FEATURES.md)） | 完成（2026-11-12）：基线 7.2.15、蓝牙、电池与 9 V 充电、休眠与按键（含睡深）、摄像头、麦克风、键盘、传感器、视频硬解都真机通过；PPS 快充（M3.2b）驱动就绪、缺 PPS 充电器未实测 |
| M4 | 外设逐项验收和长尾问题（灰闪、USB 3 方向、DP 音频等） | 进行中：#9 开机灰闪已在 `7.2.15-23` 解除；#39 冷启动选入口偶发黑屏重启等长尾待继续 |
| M5 | 维护：软件包自动重建、ColorOS OTA 后恢复流程、对外文档 | 未开始 |
| M6 | 内核基线跟到 Fedora 45 的当前内核（7.3.x 或更新），原 M3（[M3-KERNEL.md](M3-KERNEL.md)） | 暂停（2026-11-11）：跳过 GPU 时真机启动；带 GPU 时真机失败（GMU 启动时复位） |

### M1 步骤

| 步 | 内容 | 碰设备 | 状态 |
|---|---|---|---|
| 1.1 | 只读取证：ESP 备份和现有启动条目、内核产物和配置核对 | 只读 | 完成 |
| 1.2 | `kernel-opd2413` RPM（原样打包 `kern2`）；容器里验证 `kernel-install` 布局 | 否 | 离线通过 |
| 1.3 | `opd2413-firmware` RPM：62 个原厂固件 + 9 个 WCN7860 固件，逐文件校验哈希 | 否 | 离线通过 |
| 1.4 | `opd2413-device` 与 `opd2413-audio` RPM：ufs-guard、dracut 早期固件、kernel-install 插件、UCM、拓扑 | 否 | 离线通过 |
| 1.4b | QEMU：平板同款 U-Boot + 真实 ESP 副本 + Fedora 条目，systemd-boot 启动内核 | 否 | 离线通过 |
| 1.5a | 在运行中的 Armada 里只读核对安装前提 | 只读 | 完成 |
| 1.5b | 在运行中的 Armada 里把 Fedora 45 KDE 原生安装到新子卷 `fedora`、`fedora-home` | 写 `ARMADA_ROOT` | 完成（2026-11-10） |
| 1.6 | 移除两套 Armada 回滚部署腾出 ESP 空间，安装内核和设备包，加入 Fedora 条目，默认项仍是 Armada | 写 ESP、Armada 的 ostree | 完成（2026-11-10），Armada 重启验证通过 |
| 1.7 | 首次启动：kShimC 选 "Armada boot menu" → 手选 Fedora；按验收清单检查；冷启动回归 | 启动 | 完成（2026-11-10） |
| 1.8 | 切换默认项为 Fedora；换 systemd-boot 262；删除 Armada 的子卷和 ESP 上的文件 | 写 ESP 和 `ARMADA_ROOT` | 完成（2026-11-11） |

1.5–1.8 的路线、写入范围和判据见 [M1-INSTALL.md](M1-INSTALL.md)。

M1 验收清单（Fedora 下逐项真机确认）：进入 Plasma 桌面；触控和多点；KWin 使用 Adreno 830 硬件渲染；
Pogo 键盘和触控板；Wi-Fi 联网；扬声器播放；亮度调节；`systemctl --failed` 为空；
Android 分区在 Linux 下只读；重启回 ColorOS 正常。

## 功能状态（Fedora 下）

Armada 下的结论见 [HARDWARE.md](HARDWARE.md)。换了发行版后都要重验，所以这里从头记。

| 功能 | 状态 | 说明 |
|---|---|---|
| 启动链（kShimC → U-Boot → systemd-boot） | 真机通过 | Fedora 的 ESP 布局 + systemd-boot 262；多次关机重启均正常 |
| 机内启动 Fedora | 真机通过 | 2026-11-10/11，首次启动和 6 次关机重启均 `running`、失败单元 0 |
| 显示、背光 | 单屏真机通过 / 双屏 DPMS 真机失败 | `7.2.15-39.opd2413`（`2415`–`2417` + `2440`–`2445` + 扩展 `2414`）：无开机灰闪（`#9`），双路 DSI 寄存器达到原厂黄金值，单屏 10/10 轮 DPMS 真断电复亮 + `120/60/30 Hz` 在线切换 + 5 轮长短熄屏全部通过，双屏在线切刷新率正常；但外接显示器双屏 `DPMS off -> on` 第 1 轮即触发 `dsi1 cmd dma timeout` 与 `DP-1` `vblank timeout` 蓝屏（见 [TECH-DEBT.md](TECH-DEBT.md) `#47`、`#36`） |
| 触控 | 真机通过 | 用户确认触屏正常（2026-11-10）；面板重新 prepare 后触控固件也能重新下载 |
| 手写笔（OPN2405 / `OPD Pen`） | 真机通过 | 2026-12-05，`7.2.15-52`（`2457`–`2462`）+ `opd2413-firmware-16.0.10.600-3` + `opd2413-stylus-0.4-3`：CPS8601 磁吸充电/偏位/满电识别、`NT36536` 16384 级压感/±60° 倾角/硬件与 `libinput` 统一设备组防误触、OPN2405 1 秒自动 BLE 配对与 GATT/UPower 电量、实体侧键 `KEY_F21` 独占拦截自定义（`/dev/uinput` + 用户态命令）、`OPD Pen` Qt6 实时感应监控界面及 KDE 原生 `Active`/`Passive` 硬件托盘均实机验收通过 |
| GPU 硬件渲染 | 真机通过 | Fedora 原版 Mesa 26.2.6：KWin 用 OpenGL ES 3.2 / Adreno 830（freedreno），Vulkan 为 turnip；不需要带补丁的 Mesa |
| Pogo 键盘、触控板 | 真机通过 | 用户确认打字和触控板正常（2026-11-10）；日志有 libinput "touch jump" 警告；2026-11-13 `7.2.15-12`（`2408`–`2409`）支持 `s2idle` 下按键盘按键直接唤醒并点亮屏幕（休眠时 MCU 硬件关闭触控板） |
| Wi-Fi | 真机启动 | 开机自动连上家里的 Wi-Fi，SSH 可用（2026-11-10）；HE 160 MHz 2161 Mbit/s，省电模式开（默认），ping 丢包 0、4–22 ms（2026-11-11）；断线重连和长时间传输未测 |
| 扬声器 | 真机通过 | 用户确认播放、音量调节、静音正常（2026-11-10）；左右与逐颗未单独验 |
| 麦克风 | 真机通过 | 2026-11-12，7.2.15-10（`2407`）+ opd2413-audio 0.1-12，见 M3-FEATURES M3.5 |
| 蓝牙 | 真机通过 | 2026-11-12，7.2.15-2 起：音箱、耳机配对/连接/播放（M3.1） |
| 跨设备网络共享 | 真机通过（`5240 MHz` 断网记忆、BT 自愈、音频隔离与跨频切频已验；`0.1-8` 图标与 Wayland 窗口已实装） | 2026-11-14，`opd2413-netshare-0.1-3` + Companion APK 全链路（BLE/RFCOMM/`464XLAT`/蜂窝切换/重启清理）通过（`#40` 允许后台缓解）；2026-11-15 `7.2.15-24` + `0.1-4` 验通 `COUNTRY=CN`、`5240 MHz / 80 MHz` SCC（`1080.6 MBit/s`，上传 `725.36 Mbps` / 下载 `783.33 Mbps`、`ping`/`HTTPS 200`）及断网 `5745 MHz / 80 MHz` 拉起；`0.1-5` 经 WirePlumber `bluez5.roles` 剔除 `Sink`/`HF` 防蓝牙音频劫持（控制器保留 `Audio Source`/`Handsfree Audio Gateway` UUID，真无线耳机实际播放待按需复测）；`0.1-7` + 新版 APK 实机通过蓝牙断电/`rfkill` 自愈、`mode auto` 断开 `wlp1s0` 记忆 `5240 MHz` 建连（`CURL=200`）与无 `#41` 超时平滑重连、强制 `5745 MHz` 起播时按手机 `sta_freq=5240` 同会话切换 `5240 MHz`（`CURL=200`）及音频隔离回归（`5240 -> 2462 MHz` 跳过冲突 5 GHz 由离线单测覆盖；手机 `Dozing` / 后台分别受 ColorOS `OplusProxyWakeLock` 与 `OplusHansManager` 节流，需亮屏唤醒触发，见 `#40`/`#41`）；`0.1-8` + `90K` 新版 APK 统一 `icon.png` / `tray_*.png`（`128×128` 托盘、`48–256` hicolor、`432×432` Android 自适应前景与 24dp 六边形通知/磁贴单色矢量），`WAYLAND_DEBUG=client` 实测 `set_app_id("opd-netshare")` 与 `xdg_toplevel_icon_manager_v1.set_icon` 发送成功，会话 Qt 探针四态及 D-Bus SNI `idle`/`off`（`0.40x`）/`advertising` 切换通过（`connected` 实时 SNI 切换待手机亮屏建连目视） |
| 休眠 | 真机通过 | 2026-11-12：s2idle，电源键/合盖/RTC 唤醒，挂起时 CX 塌陷约 98 %（M3.3）；2026-11-13 `7.2.15-12` 增补 `2410`（`LLCC_ISLAND1` `res_ways`）修冷启动 30–60 s 内早休眠 `PS_HOLD` 硬件复位，并加 Pogo 键盘空格键唤醒（无调试服务冷启动 21 s 实测通过）；拔线待机耗电未测 |
| 充电（9 V PD） | 真机通过 | 2026-11-12，7.2.15-3 起（M3.2a）；PPS 快充驱动已装、待电量低于 75 % 实测（M3.2b） |
| 电量、温控 | 真机通过 | 电量、电流（符号正确）、温度读数正常（M3.2a）；温控未单独验 |
| 传感器、自动旋转 | 真机通过 | 2026-11-12，opd2413-sensors（M3.4c）：自动旋转、环境光、指南针、陀螺仪；KDE 无自动亮度 |
| 摄像头 | 真机通过 | 2026-11-12 起；2026-11-15 Stage 1 `libcamera-0.7.2-5.fc45.opd2413.3` 完成 `0101`–`0107` 补丁及高光零溢出/16:9 居中视角调校，Stage 2 `opd2413-camera-0.1-1` 通过前/后摄 ZSL 多帧 RAW10 HDR+（`black_level_10b=64.0`、中性灰黑阴影、EXIF 完整）及 `opd-camera` Qt6 Wayland 实况预览与 `opd-face` 协同；2026-11-16 升级 `opd2413-camera-0.1-2`（`LUX` 中心加权自动亮度、暗部归零/肤色保护鲜艳度、后摄 AF 控制）并随默认内核 `7.2.15-29.opd2413`（补丁 `2435`）持久化修复后摄 `cn3927` 物理对焦：`cn3927` 原生加载、晨光实拍 Contrast AF 锁定 `af_state=2`（`2.053D`）与手动 `0.0D`/`10.0D` 近距贴纸清晰切焦、5 秒 Wayland GUI 冒烟及用户真机试用均零 CCI 超时通过，`opd2413-face` 与 `wireplumber` 协同正常，`#42` 已消号（室内后摄白墙略带轻微偏黄绿暖调按需微调） |
| 人脸识别解锁（`opd2413-face`） | 真机通过 | 2026-11-15，`opd2413-face-0.1-10`（锁屏屏保待命→唤醒视觉扫描→刷脸解锁、`sudo`/`polkit` 人脸授权、冷启后解锁、Qt 录入向导及 `face-smile` 图标均经用户实测通过）；2026-11-17 升级 `0.1-12` + `polkit-kde 6.8.3-1.fc45.opd2413.1` 增补授权弹窗显式确认按钮；2026-11-19 升级 `0.1-13` + `polkit-kde 6.8.3-1.fc45.opd2413.2` 统一锁屏与授权弹窗人脸图标为单色微笑脸（`preferences-desktop-emoticons-symbolic`）并经目视验收通过 |
| 视频硬解 | 真机通过 | 2026-11-12（M3.4a）：固件 600-2 后 GStreamer 硬解 H.264/HEVC，Showtime 为默认播放器；VP9 走软解；mpv/Firefox 仍软解（ffmpeg-free） |
| DP 外接显示 | 真机通过 | 2026-11-22，`7.2.15-33`/`-35`（`2438`）：外接 4K KVM 显示器扩展屏幕、内置 USB 2.0 Hub/KVM 键鼠与输入源切换提示均正常（DP 音频未单独验） |
| USB 3 双向 | 真机通过 | 2026-11-22，`7.2.15-35`（`2439`，`pmic-glink` 补充 `orientation-gpios = <&tlmm 61 GPIO_ACTIVE_HIGH>`）：RTL9210 NVMe 硬盘盒正插（`normal`）与反插（`reverse`）均稳定握手 `Bus 002` `10000M`（USB 3.2 Gen 2） |
| 合盖、电源键、音量键 | 真机通过 | 合盖/电源键挂起唤醒（M3.3）；音量键正常；键盘 Esc、麦克风键、锁屏键（M3.6）。拔线时关机不会自动开机 |
| SELinux enforcing | 真机通过 | 内核 3 加入 selinux；首启 relabel 23 s；permissive 和运行中 enforcing 下用户试用触控、键盘、声音、亮度、浏览器、设置均无拒绝；改为开机 enforcing 后冷启动 AVC 0（2026-11-11） |
| 防火墙 | 真机启动 | firewalld `running`，public 区绑定 wlp1s0；SSH 可连；规则本身未逐条验证 |
