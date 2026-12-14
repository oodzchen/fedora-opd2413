# 7.2.15 内核（M3 的基线）

内核 3（`7.2.6-3.opd2413`）的全部补丁移到 Linux 7.2.15，与 erhai v0.7.2 的基础（erhai 仓库 `497791a0a` "Linux 7.2.15"）对齐。
功能不变，只换上游版本；之后的 erhai 功能在这个基线上逐项加（[docs/M3-FEATURES.md](../../docs/M3-FEATURES.md)）。

## 输入

| 输入 | 来源 |
|---|---|
| 上游源码 | erhai 仓库提交 `497791a0a` 的 `git archive`（即 Linux 7.2.15） |
| 补丁序列、板级 DTS | `kernel/armada-7.2.6/`（302 项） |
| 本机补丁 | `kernel/opd2413/1411`、`1412` |
| 配置 | 内核 3 的 `.config` + `olddefconfig`，关闭 `LOCALVERSION_AUTO`（源码在 git 树里时它会给版本号加 `-g<哈希>`） |

应用：`tools/kernel/apply-armada-series.sh <干净的 7.2.15 树>`，全部严格匹配（`patch -F0`，每个 hunk 都要成功）。

## 与 7.2.6 序列的差别

| 补丁 | 处理 | 原因 |
|---|---|---|
| `0048a` drm/msm/dsi: round the byte clock rate after reparenting | 跳过（脚本先反向核对确实已在） | Dmitry Baryshkov 的上游修复，7.2.15 稳定版已收录 |
| `0048` drm/msm/dsi: reparent byte/pixel src to XO on disable | 用 `refreshed/` 里的版本 | 上一条修复删掉了结构体里的 `byte_intf_clk_rate`，第一块的上下文变了；插入位置人工核对 |
| `1145` wifi: ath12k: optional cfg_static_window hif op | 用 `refreshed/` 里的版本 | 7.2.15 去掉了 `hif_ops.panic_handler`，上下文变了 |
| `0532` hwmon: pwm-fan: run the fan while charging in s2idle | 用 `refreshed/` 里的版本 | 7.2.15 改了 `pwm_fan_cleanup()` 的结尾，第 10 块（新函数，插在 `pwm_fan_probe()` 前）手工放到同一位置 |

刷新版保留原补丁头和作者，只改上下文。其余 298 个补丁原样严格应用。

## 离线核对（2026-11-11）

- 补丁序列改过的 414 个文件里，只有 22 个与内核 3 源码不同，抽查都是上游稳定版的修复（pwm-fan 定时器清理、ath12k 去掉 panic handler、
  input 清零、DPU flush 掩码等）；显示相关的 `dsi_host.c` 与内核 3 完全相同。
- 配置与内核 3 只差 7.2.15 新增的三个默认值（`ARM64_ERRATUM_3821522`、`ARM64_WORKAROUND_BROKEN_AMU_CONSTCNT`、`CC_OPT_INLINE_MEMSET`）。
- `sm8750-oneplus-pad2pro.dtb` 反编译后与内核 3 完全相同；模块清单相同（1770 个）；编译警告与内核 3 同类（第三方驱动缺函数原型）。
- `tests/package-install-test.sh` 通过（initramfs 66 个设备固件齐全）。

构建记录在主机 `out/m3k/`（源码树、`build.sh`、日志），包是 `out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-1.opd2413.aarch64.rpm`。

## M3 功能补丁（基线之上）

基线之后的功能改动按 [docs/M3-FEATURES.md](../../docs/M3-FEATURES.md) 的顺序逐项加，每项真机通过后才加下一项：

| 位置 | 内容 |
|---|---|
| `patches/series`、`patches/*.patch` | 功能补丁，`tools/kernel/apply-opd2413-features.sh <树> [最后一个编号]` 严格应用（`patch -F0`） |
| `config/*.config` | 配置片段，按文件名顺序追加到内核 3 的 `.config` 之后再 `olddefconfig`（后写的赋值覆盖前面的） |

| 版本 | 内容 |
|---|---|
| `7.2.15-1` | 基线（上面各节） |
| `7.2.15-2` | M3.1 蓝牙：`2001`（erhai `5fbc7cbd1`，hci_qca 断电时复位 IBS 状态）+ `m3-1-bluetooth.config`（RFCOMM TTY、BNEP） |
| `7.2.15-3` | M3.2a 电池与充电：`2101`（erhai v0.7.2 的 battmgr 整文件：电流符号、去掉 POWER_NOW、充电阈值改用属性 24、USB 外设供电、固定 9 V PD、充电通知不唤醒）。PPS 驱动（`CHARGER_ERHAI_PPS`、`CHARGER_SC8547A`）不编译 |
| `7.2.15-4` | M3.2b PPS：`2102`（wcd939x-usbss 的 D+/D- 切换）、`2103`（SC8547A 电荷泵和 erhai PPS 引擎）+ `m3-2b-pps.config` |
| `7.2.15-5` | M3.4b 摄像头：`2301`–`2346`（erhai 的相机系列 46 个提交）+ `m3-4b-camera.config` |
| `7.2.15-6` | M3.5 麦克风（候选）：`2401`（erhai 的 lpass-tx/va-macro，显式时钟管理 + TX HPF 控件） |
| `7.2.15-7` | 实验（不保留）：本机音频通路 14 个文件换成 erhai 版本，麦克风仍坏，排除内核音频驱动 |
| `7.2.15-8` | M3.6 `2403`（Esc 键报 `KEY_ESC`）；还带过 `2402`（恢复 SoC 的 TX SoundWire 端口描述），后来证明不需要、已从 series 去掉 |
| `7.2.15-9` | M3.5 候选：`2404`–`2406`（erhai 的 ADSP 消息修复：q6v5、GLINK、APR） |
| `7.2.15-10` | M3.5 麦克风根因修复 `2407`（wcd939x 按声道报告/切换 SoundWire 开关）；去掉 `2402`，TX SoundWire 布局回到 erhai 的 |
| `7.2.15-11` | M3.6 键盘休眠唤醒 `2408`、`2409`（共享 RX `gpio3` 休眠态 `input-enable + bias-pull-down` 与 `wakeup` 中断，4 簇脉冲过滤屏蔽 10 s 脉冲与 22.66 s 电池包拍频重合，仅真实按键唤醒） |
| `7.2.15-12` | M3.3 s2idle 修复 `2410`（erhai `b30d759d3`：`LLCC_ISLAND1` 使用 `res_ways = 0x7fffffff` 替代 `bonus_ways`，修 `2401` 引入后冷启动早休眠在 `PM: suspend-to-idle` 后触发 `PS_HOLD` 复位的问题） |
| `7.2.15-18` | 显示与夜览：`2411`（按共享 `hw_ctl` 延后一次 `phys_cleanup`，保持 `phys_0 -> phys_1` 停用顺序）、`2412`（预分配 DSPP 且不因 `ctm` 强制 `mode_changed`）、`2413`（恢复 `60/30 Hz`） |
| `7.2.15-22` | 显示 `2414`（`dpu_encoder_virt_atomic_disable()` 按 `new_state && new_state->active` 仅对在线 modeset 跳过 `INTF_MODE_VIDEO` 的 `trigger_flush`/`trigger_start`，解决 `-18` 手动 60 Hz 切换卡死与 `-20`/`-21` DPMS 超时互斥；技术债记为 `#36`/`#37`） |
| `7.2.15-23` | 开机灰闪 `2415`–`2417`（`ktz8866`/`led_bl` 同步真实关断 bootloader 遗留背光，`dispcc-sm8750` 延迟到 `led-backlight` 就绪并关断背光后再注册/停泊 `mdp_clk_src`；TECH-DEBT `#9`） |
| `7.2.15-24` | 5 GHz 调控域 `m3-wifi-reg.config`（启用 `CONFIG_EXPERT`、`CONFIG_CFG80211_CERTIFICATION_ONUS`、`CONFIG_ATH_REG_DYNAMIC_USER_REG_HINTS`，配合 `/etc/sysconfig/regdomain` `COUNTRY=CN` 支持动态用户调控域提示与非 DFS 5 GHz AP 信道） |
| `7.2.15-25` | 功耗与续航 Batch 1：`2418`–`2422`（erhai `62ed205f1..6f237b23c`，将 `adreno_gmu` 注册为独立驱动绑定到 `3d37000.gmu` 并解决 `fw_devlink` `sync_state` 依赖，TECH-DEBT `#34`）、`2423`（erhai `1055cf6dc`，GMU 接管带宽后释放内核 `set_initial_bw` 遗留的 DDR 最高频投票）、`2424`（erhai `39919af08`，修正 `a6xx_gmu_rpmh_dep_votes_init()` 传入 `gpu->pdev->dev` 以生成正确的 RPMH 依赖投票表） |
| `7.2.15-26` | 功耗与续航 Batch 2：`2425`（erhai `c5590c6a0`，允许非 x86 原生热插拔根端口进 D3）、`2426`（erhai `81aafa28f`，保留活跃 PCIe 控制器/PHY 的唤醒路径）、`2427`（erhai `39636e8c3` + `f12f2ab7a`，给 `gcc_pcie_0_{phy_,}gdsc` 添 `GENPD_FLAG_ACTIVE_WAKEUP`）、`2428`（erhai `870167fad`，板级 DTS `&pcieport0` `wake-gpios` 改为 `GPIO_ACTIVE_LOW`）、`2429`（erhai `627372bef`，`dwc3-qcom` 休眠期延迟 VBUS role override 更新）、`2430`（erhai `a1576b156`，避免 `qmp-combo` probe 窗口误进 runtime suspend）+ `m3-3-power.config`（`CONFIG_HOTPLUG_PCI_PCIE=y`）；上机配合移除 `pcie_ports=compat` 与 `fw_devlink.sync_state=timeout` 并加 `mem_sleep_default=s2idle` |
| `7.2.15-27` | 功耗与续航 Batch 3（`TECH-DEBT #19` 面板熄屏/休眠真断电）：`2431`（erhai `5930568b2`，每次 `dsi_pll_enable_pll_bias()` 编程 `PLL_SYSTEM_MUXES`）、`2432`（erhai `8ebec9278`，传播 DSI 时钟父级/速率/使能失败并平衡 `pm_runtime` 引用）、`2433`（回退 `1411`，恢复 `novatek_nt36536_unprepare()` 关断 `vddio`/`lcd_vsp`/`lcd_vsn`） |
| `7.2.15-28` | 冷启动竞态修复：`2434`（`q6dsp-lpass-clocks.c` 将 `dev_set_drvdata(dev, cc)` 提前到 `devm_clk_hw_register()` / `devm_of_clk_add_hw_provider()` 之前，消除并发加载 `va_macro` 等驱动在窗口期调用 `clk_prepare_enable()` 触发 `cc->desc`〔`0x348`〕空指针 Oops 并永久死锁 `clk_prepare_lock` 的问题） |
| `7.2.15-29` | 后摄音圈对焦修复（`TECH-DEBT #42`）：`2435`（修正 `cn3927` `device_link_add` 中 `consumer`/`supplier` 方向为 `sc1300cs -> cn3927` 并在传感器已激活时附加 `DL_FLAG_RPM_ACTIVE`，补上 `0x08=0x6f` 解锁后 OEM `100 us` 稳定延时、`CN3927_PARK_STEP=64` 与 `cn3927_write()` I2C 重试，消除 `ac7b000.cci` 超时） |
| `7.2.15-30` | Pogo 键盘触摸板修复：`2436`（注册 `ABS_MT_TOOL_TYPE` 按 `slot[0] & BIT(0)` 上报手指/掌触置信位，并将 `0x2f` 1 s 心跳抬指限定在 `tp_rx_err` 且超 `250 ms` 无新触控帧时） |
| `7.2.15-31` | 游戏性能基座（阶段 1B）：`m4-gaming.config`（仅新增 `CONFIG_CPU_IDLE_GOV_TEO=y`，零代码改动，配合 `opd2413-gaming` tmpfiles 开机切换 `cpuidle=teo`） |
| `7.2.15-32` | 启动偶发黑屏硬复位修复（`TECH-DEBT #39`）：`2437`（板级 DTS 新增原厂 `splash@fc800000` `0x2b00000` `no-map` 保留区，消除全局 CMA 与活跃 144 Hz bootloader 显存重叠导致 `qcom_scm_pas_init_image()` 期间触发 XPU 硬件复位） |
| `7.2.15-33` | Type-C 4-lane DP 下 USB 2.0（KVM 键鼠/Hub）修复：`2438`（`wcd939x_usbss_set()` 在 `TYPEC_DP_STATE_C`/`E` 下同步开启 `enable_usb = true`，不再断开 D+/D- 开关） |
| `7.2.15-34` | 实验（极性反）：`2439` 初版误用 `GPIO_ACTIVE_LOW`，正反插均降速 480M |
| `7.2.15-35` | Type-C USB 3.x 正反双向修复：`2439` 修正为 `orientation-gpios = <&tlmm 61 GPIO_ACTIVE_HIGH>`（与 SM8750 MTP/QRD 一致），纯 USB 3.x 正反插均可满速 10 Gbps |
| `7.2.15-36` | 实验已撤回：显示熄屏/DPMS 黑灰屏花屏修复候选 `2440`–`2445`（`2443` 末 hunk 误落入 `8650`；补丁已归档至 `private/display-dpms-grey-20261122/patches-shelved/`，现行树已回退 `2439`） |
| `7.2.15-37` | 实验已撤回：修正 `2443` 至 `dsi_phy_3nm_8750_cfgs.ops`（双屏长短熄屏灰黑屏未解） |
| `7.2.15-38` | 实验已撤回：尝试 erhai `2446`–`2449` 替换 `2411`/`2414`，单屏首轮 DPMS 即 `dsi1 cmd dma timeout` 与 `VBIF AXI halt` 失败 |
| `7.2.15-39` | 实验已撤回：扩展 `2414` 覆盖保电态；单屏 10/10 通过，双屏首轮即 `dsi1 cmd dma timeout` 与 `DP-1` 蓝屏（`真机失败`） |
| `7.2.15-40` | 实验已撤回：`dpu_crtc_atomic_begin()` 复位 `CTL` 触发 `CTL_SW_RESET_OVERRIDE`，致 `DSI-1` 黑屏/竖向彩条（`真机失败`） |
| `7.2.15-41` | 实验已撤回：将 DSI `hw_ctl` 复位迁至 `dpu_encoder_virt_atomic_enable()`；4 s 短熄屏 9/9 通过，15 s 长熄屏欠载卡死 `sspp_8`（`真机失败`） |
| `7.2.15-42` | 实验已撤回：`2447` 修好长熄屏 `0 KB/s` 欠载，但叠加 `2448`–`2459` 致 4 s 短熄屏 0/5 欠载且 `2449` 破坏 `88e8000.phy` `s2idle`（`真机失败`） |
| `7.2.15-43` | 实验已撤回：仅保留 `2440`–`2446` + `2447`，`0` 欠载但长熄屏后因后置 `CTL_0` 复位仍卡死 `sspp_8`（`真机失败`） |
| `7.2.15-44` | 实验已撤回：`2446` 在 `msm_atomic_commit_tail()` 提前 `commit_modeset_enables()` 至 `commit_planes()` 前，重启即内置屏花屏、外接 `DP-1` 蓝屏（`真机失败`；已卸载并全面回退 `7.2.15-35` 基线 `2439`） |
| `7.2.15-45` | 拔线后单屏熄屏修复（回退内核，`真机通过`）：`2440`（erhai `762bd1bc814f`，DP 插入态仅持 1 份 runtime PM 引用，消除拔出外接屏后 `af54000.displayport-controller` 泄漏钉死 `MDSS GDSC`）+ `2441`（非 eDP DP 控制器启用 3 s `autosuspend`，吸收 ~1 s HPD 脉冲且拔线 3 s 后释放 `MDSS GDSC`） |
| `7.2.15-46` | 实验已撤回：`#47` 双屏/保电态候选（在 `-45` 上叠加 `2442`–`2447` SM8750 双路 DSI 同步、`2448` 首帧带宽与 `2449` `DPMS off` 末尾软复位 `CTL`）；实机双屏短熄屏（`4 s`）及外接 `DP-1` 正常、内核 0 报错，但 `16–18 s` 长熄屏仅 1 轮恢复、其余内置屏仍背光黑屏（`真机失败`）；按用户决定不再继续深挖 `#47`，补丁已归档至 `private/display-dpms-grey-20261122/patches-shelved/`，现行树回退至已验收的 `7.2.15-45`（`2441`） |
| `7.2.15-47` | Type-C 扩展坞 Alt Mode Mux 竞争修复（阶段 1，已由 `-49` 取代）：`2442`（`ucsi_partner_change()` 在 `PARTNER_FLAG_ALT_MODE` 置位时不再覆写回 USB 模式）+ `2443`–`2445`（erhai QMP PHY `qmpphy_mode_committed`、DPCD `link_info` 清零与 `channel_eq_ok` 返回值检查）；消除 `mode=5 -> mode=1` 覆写、USB 3.2 掉线与桌面卡死，但插充电器 PD 角色切换后暴露 DP 外带 HPD 重试与冗余重训缺陷 |
| `7.2.15-48` | Type-C 扩展坞 PD 角色切换与 DP 热插拔恢复（阶段 2，已由 `-49` 取代）：`2446`–`2452`（erhai 共享 QMP USB3 PCS `SW_PWRDN` 上电、移除过时 `pipe_clk` 释放、修复重试耗尽误报成功、DP PHY/时钟幂等释放防 `power_count` 下溢、HPD 串行化与反插 AUX 重试）+ `2453`（移除 `on_stream()` 冗余二次重训并支持 USB-C 外带 HPD 重试）；USB 3.2 与插拔充电器彻底稳定，但降频到 HBR2 后未同步 `panel->link_info.rate` 引起超带宽画面扭曲与 `4K@30` 右侧竖条 |
| `7.2.15-49` | Type-C 扩展坞 USB 3.2 + HDMI 2.0 + PD 全链路修复（回退内核，`真机通过`）：在 `-48` 上新增 `2454`（链路降频后同步 `panel->link_info.{rate,num_lanes}`、按真实带宽重算 `bpp` 并重写 `REG_DP_CONFIGURATION_CTRL`，超带宽或训练失败时异步触发 `DRM_MODE_LINK_STATUS_BAD` + connector hotplug 重协商）；实测 USB 3.2 Gen 2（`10000M`）、`4K@60Hz`（2-lane HBR3）与插拔充电器全通过 |
| `7.2.15-50` | SoundWire 休眠唤醒空指针 Oops 修复（回退内核，`真机通过`）：在 `-49` 上新增 `2455`（erhai `07414e15d`，`wcd_interrupt_callback()` 转发共享中断后对无本地 `regmap` 的 RX 从设备直接返回 `0`、检查 TX 路径 `regmap_read()` 错误并统一返回 `0`），消除 `s2idle` 唤醒时 `irq/275-soundwi` 空指针崩溃及后续休眠死锁；实测连续两轮 `rtcwake -m mem -s 5` 休眠唤醒零 Oops、IRQ 275/276 正常，保留 `-49` 作回退 |
| `7.2.15-51` | DRM 翻页与 `hw_done` 竞态修复（回退内核，`真机通过`）：在 `-50` 上新增 `2456`（源自 `Zaviya` `0007` 补丁，先于 `complete_flip()` / `disable_commit()` 通知 `drm_atomic_helper_commit_hw_done()`），消除 `kwin_wayland` 高频提交下的 `Atomic commit failed: EBUSY` |
| `7.2.15-52` | 一加官方智能手写笔全链路适配（回退内核，`真机通过`）：在 `-51` 上新增 `2457`–`2462` + `m4-stylus.config`（来自新活跃上游 `yzddmr6/linux-sm8750` 的 `pmic_glink_client_neuter()`、`CPS8601` 磁吸无线充电驱动与 DTS、`nt36536` 默认开扫描，以及扩展 uevent、笔倾角符号/方向修复、硬件掌触拒识+严格护盾与灵敏度/防抖/笔型号扩展指令；启用 `CONFIG_CHARGER_CPS8601=m` 与 `CONFIG_HID_BATTERY_STRENGTH=y`） |
| `7.2.15-53` | MSM GEM shrinker 阻塞等待控制（回退内核，`真机通过`）：在 `-52` 上新增上游补丁 `2463`（Rob Clark，`eviction_can_block` 模块参数），配合 `opd2413-device-0.1-17` 开机设 `/sys/module/msm/parameters/eviction_can_block = 0` 跳过 `active_purge`/`active_evict` 的 `40 ms × N` 阻塞等待，根治高内存压力下 `msm_ioctl_gem_submit()` 持 `dma_resv` 锁重入直接回收拖死 `gpu-worker` 与整桌面的问题；冷启动重压实测（`pgscan_direct = 162 万` 页、`allocstall = 11,330` 次）下 `gpu-worker` 最长 `D` 由 `2.4–7.0 s` 降至 `0.125 s`、KWin `memory PSI = 0 ms`、零卡死，已 `boot-select default` 固化 |
| `7.2.15-54` | UFS `s2idle` 唤醒失败自动恢复与 MCQ 队列保护（回退内核，`真机通过`）：在 `-53` 上新增上游补丁 `2464`（Brian Kao，`__ufshcd_wl_resume()` 失败时将 `UFSHCD_STATE_ERROR` 置回 `UFSHCD_STATE_RESET` 并调度 `ufshcd_force_error_recovery()`，消除 `spm_lvl=5` 偶发唤醒失败后永久死盘、`Read-error on swap-device` 刷屏与日志无法落盘问题）与 `2465`（Stanley Jhu，`ufshcd_err_handler()` 在 HBA 未激活或链路仍断开时跳过未重配的 MCQ 完成队列轮询）；冷启动与 7 轮含 `131 MiB` 活跃 swapfile `s2idle` 全通过 |
| `7.2.15-55` | Wi-Fi `s2idle` 唤醒恢复调控域（**默认内核，`真机通过`**）：在 `-54` 上新增上游补丁 `2466`（Stian Knudsen / `Reviewed-by: Baochen Qiang`，`ath12k_core_resume()` 固件重启完成后立即重发 `WMI_SET_CURRENT_COUNTRY_CMDID` 恢复休眠前 `ar->alpha2` 国家码，冷启动与 `s2idle` 休眠唤醒实测直接保持 `CN`、零 `US`/6 GHz 回退，`opd-netshare` `< 1 s` 自动双栈重连，已 `boot-select default` 固化） |
