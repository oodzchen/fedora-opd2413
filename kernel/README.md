# 内核

当前主力内核分支为 **`opd2413-7.2/`（Linux 7.2.15 基线，已验收到 `7.2.15-55.opd2413`）**。
每个补丁的原作者、来源提交与修改说明统一登记在 [PATCHES.md](PATCHES.md)，逐版本的变更记录在 [opd2413-7.2/README.md](opd2413-7.2/README.md)。

---

## 目录总览

| 目录 | 角色 | 状态 |
|---|---|---|
| `opd2413-7.2/` | **现役主力内核**（Linux 7.2.15 + 功能补丁序列 `2001`–`2466` + 配置片段） | 现役默认（`7.2.15-55.opd2413`） |
| `armada-7.2.6/` | M1 时期从 Armada `oneplus-pad-2-pro` 导入的基础补丁序列（302 项）与板级 DTS | 仍作为 `apply-armada-series.sh` 的上游补丁输入 |
| `opd2413/` | M1 时期在 `armada-7.2.6` 之上的补充补丁（`1411`、`1412`）与 `fedora-netfilter-lsm.config` | 仍被 `apply-armada-series.sh` 引用（其中 `1411`/`1412` 已在后续序列中由 `2433`/`2413` 覆写/回退） |
| `opd2413-7.3/` | 曾尝试的 Fedora 7.3.3 基线三方合并序列 | 暂停归档（M6，见 [../docs/M3-KERNEL.md](../docs/M3-KERNEL.md)） |
| `experiments/` | 早期排查用的诊断补丁 | 仅归档，不进正式内核 |

---

## 现役基线：`opd2413-7.2/`（Linux 7.2.15）

路线说明见 [../docs/M3-FEATURES.md](../docs/M3-FEATURES.md)，版本演进明细见 [opd2413-7.2/README.md](opd2413-7.2/README.md)。

### 源码与补丁准备

1. 准备一份干净的 **Linux 7.2.15** 源码树（如来自 kernel.org 稳定版 `linux-7.2.15.tar.xz` 或上游 `497791a0a` 基线）。
2. 先应用 Armada 基础序列、板级 DTS 与 `1411`/`1412`（全部以 `patch -F0` 严格校验，自动跳过 `7.2.15` 已收录的 `0048a` 并使用 `opd2413-7.2/refreshed/` 里的 3 个刷新补丁）：
   ```sh
   tools/kernel/apply-armada-series.sh <干净的-7.2.15-源码树>
   ```
3. 再按序严格应用 OPD2413 功能与修复补丁序列（`kernel/opd2413-7.2/patches/series`）：
   ```sh
   tools/kernel/apply-opd2413-features.sh <源码树> [可选:停止编号]
   ```

### 配置、编译与打包

- **配置合并**：在基线 `.config`（含 `armada-kernel.config.overrides` 与 `kernel/opd2413/fedora-netfilter-lsm.config`）之上，按文件名顺序合并 `kernel/opd2413-7.2/config/*.config`（关闭 `LOCALVERSION_AUTO` 防止版本号混入 `-g<hash>`），再执行 `make ARCH=arm64 olddefconfig`：
  - `m3-1-bluetooth.config`（RFCOMM TTY、BNEP）
  - `m3-2b-pps.config`（SC8547A 电荷泵与 PPS 引擎）
  - `m3-3-power.config`（`CONFIG_HOTPLUG_PCI_PCIE=y`）
  - `m3-4b-camera.config`（摄像头驱动与 SM8750 CAMSS）
  - `m3-wifi-reg.config`（动态用户调控域提示与 5 GHz 非 DFS AP）
  - `m4-gaming.config`（`CONFIG_CPU_IDLE_GOV_TEO=y`）
  - `m4-stylus.config`（`CONFIG_CHARGER_CPS8601=m`、`CONFIG_HID_BATTERY_STRENGTH=y`）
  > **当前已知缺口**：开发期 7.2.15 一直沿用内核 3（`7.2.6-3.opd2413`）的 `.config` 作为起点（已运行系统可从 `/proc/config.gz` 导出），仓库尚未提交一份完整的基线 `.config` 和一键编译脚本，后续将补齐。

- **交叉编译与打包为 RPM**：
  ```sh
  # 在配置好的源码树内编译内核、DTB 与模块（版本号示例：7.2.15-55.opd2413）
  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION=-<N>.opd2413 -j"$(($(nproc)-1))" Image dtbs modules
  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION=-<N>.opd2413 \
       INSTALL_MOD_PATH=<stage> INSTALL_MOD_STRIP=1 modules_install

  # 将 arch/arm64/boot/Image 拷至 <stage>/lib/modules/<kver>/vmlinuz，
  # 将 arch/arm64/boot/dts/qcom/sm8750-oneplus-pad2pro.dtb 拷至 <stage>/lib/modules/<kver>/dtb/qcom/，
  # 清理 build/source 符号链接后打成 tar.zst，再打包为 RPM：
  tools/build-kernel-rpm.sh out/m3k/kernel-7.2.15-<N>.opd2413.tar.zst 7.2.15-<N>.opd2413 1
  ```

### 构建与版本规则

- **版本号唯一且不能互为前缀**：统一使用 `7.2.15-<N>.opd2413`，每次构建 `<N>` 递增且不复用。`kernel-install remove` 卸载内核时会通配删除 `fedora-<kver>*.conf`，版本号互为前缀会误删其他条目。
- **模块 `.BTF` 必须与同次构建的内核配套**：旧模块配新内核会加载失败，内核与模块必须同次编译并打包安装。
- **必须加 `INSTALL_MOD_STRIP=1`**：不 strip 的模块目录可达 2 GB 以上；`INSTALL_MOD_STRIP=1` 仅移除调试段，保留 `.BTF`。
- 合并配置片段后应确认每项预期配置都实际生效（若依赖项为模块，`=y` 可能被降为 `=m`）。

---

## 历史基线归档

### 1. `armada-7.2.6/` 与 `opd2413/`（M1 初期基线，已退役）

M1 阶段（2026-11-10 至 2026-11-11）用于“只换 Fedora 用户态、保持已验证内核不变”的验证，曾产出 `7.2.6-1`（原 Armada `kern2` 产物重打包）、`7.2.6-2`（加 `1411`、`1412`）与 `7.2.6-3`（加 `fedora-netfilter-lsm.config`，首次在平板跑通 SELinux `Enforcing` 与 `firewalld`）。

2026-11-12 切到 `7.2.15-1.opd2413` 并验收后，`7.2.6` 系列已从平板卸载；`armada-7.2.6/` 中的补丁序列和板级 DTS 仍作为 `apply-armada-series.sh` 的输入保留在仓库中。

### 2. `opd2413-7.3/`（Fedora 7.3.3 基线，暂停至 M6）

2026-11-11 曾基于 Fedora 45 `kernel-7.3.3-300.fc45.src.rpm` 三方合并 erhai v0.7.2 与 Armada 显示交接补丁（`0001`–`0003` + `opd2413.config`，启用 `EFI_ZBOOT`）。因 7.3 在本机引入了 GMU 启动复位、Wi-Fi 异常及音频延迟等问题且上游尚未跟进 7.3，按 2026-11-11 决定暂停（归入 M6，详细取证与状态见 [../docs/M3-KERNEL.md](../docs/M3-KERNEL.md)），待上游内核主线推进后再重新评估。
