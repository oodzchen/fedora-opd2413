# 内核升级与回滚

在平板上装新的 `kernel-opd2413`、改启动参数、测试新内核与退回旧内核的标准流程。内核源码与构建方法见 [../kernel/README.md](../kernel/README.md)，菜单与无人值守重启工具见 [BOOT-CONTROL.md](BOOT-CONTROL.md)。

## 先知道的几件事

- **ESP 容量与保留数量**：ESP 共 512 MiB（FAT16），单套 7.2.15 内核 + hostonly initramfs 约占 124–128 MB。
  `opd2413-device` 在 dnf 配置里设置了 `installonly_limit=2`（用 `dnf install` 装第 3 个时会自动卸载最旧的那个）；如果手工使用 `rpm -ivh --nosignature` 安装，则不受 `installonly_limit=2` 约束，**务必先检查 `df -h /boot/efi`**，最多只保留 3 套内核（确保有 140 MB 以上空闲空间再装新内核）。
- **固定默认回退项再测试**：如果 `loader.conf` 写着通配符 `default fedora-*`，systemd-boot 会自动选版本最高的条目，装完新内核下次重启就会直接进它。因此**装新内核前，先用 `boot-select default <当前已验收条目>` 把默认项锁在稳定内核上**，再用 `boot-select next` / `tools/tablet-reboot.py --entry` 一次性启动新内核测试。
- **U-Boot 的 EFI 变量在系统运行时只读**：`bootctl set-default`、`bootctl set-oneshot` 都会失败，一律用 `/usr/libexec/opd2413/boot-select` 代替。开机手工选回退入口：kShimC 选 **"Fedora boot menu"**，再在 systemd-boot 菜单里选旧内核。
- **不要创建 `/etc/kernel/tries`**：systemd-boot 的启动计数（条目名里的 `+N`）依赖改名，U-Boot 的只读 UFS 会拒绝改名并报 `Failed to rename ... Access denied`。
- **ramoops 取证**：热复位后 ramoops 保留（长按电源会丢），`opd2413-pstore-keep.service` 会在下次开机时按计数器归档到 `/var/lib/opd2413-pstore/`（保留最新 20 份），用 `tools/bootlog/fetch-bootlogs.py` 取回（见 [BOOT-LOGGING.md](BOOT-LOGGING.md)）。
- **kShimC 会记住上次选的菜单项**（ESP 上的 `KSHIM.CHO`）：手工选过 "Fedora boot menu" 之后，进入系统记得执行 `boot-select kshim Fedora` 改回，否则每次开机都会停在 systemd-boot 菜单。
- **版本号不能互为前缀**：卸载内核时 `kernel-install` 会通配删除 `fedora-<kver>*.conf`。版本号统一采用 `7.2.15-<N>.opd2413`（`<N>` 递增不复用）。
- **每个条目带自己的 DTB**（`/fedora/<kver>/sm8750-oneplus-pad2pro.dtb`）：回滚内核时 DTB 一起回滚；`95-opd2413-dtb.install` 同时维护固定路径 `/dtbs/qcom/sm8750-oneplus-pad2pro.dtb`。
- 不要在 ESP 上手工新建以 `fedora-` 开头的条目：会被 `default fedora-*` 匹配，也可能被卸载通配误删。

## 装新内核（推荐测试流程）

**前提**：当前运行的内核已真机通过，且已在 `boot-select status` 确认状态正常；ESP 空闲空间 >= 150 MB（如已存 3 套内核，先卸载最旧的一套）。

```sh
# 1. 宿主机打包并校验后传到平板
tools/build-kernel-rpm.sh out/m3k/kernel-7.2.15-<N>.opd2413.tar.zst 7.2.15-<N>.opd2413 1
OPD_OS=fedora private/scp.sh out/rpmbuild/RPMS/aarch64/kernel-opd2413-7.2.15-<N>.opd2413.aarch64.rpm /var/tmp/

# 2. 平板（root）：锁死当前稳定内核为默认项，确认 ESP 空间与 KSHIM.CHO 基线
rpm -q kernel-opd2413
/usr/libexec/opd2413/boot-select status
/usr/libexec/opd2413/boot-select default "fedora-$(uname -r).conf"
sha256sum /boot/efi/KSHIM.CHO
df -h /boot/efi

# 3. 安装新内核（用 dnf install，或需保留 2 个回退时用 rpm -ivh --nosignature）
dnf install /var/tmp/kernel-opd2413-7.2.15-<N>.opd2413.aarch64.rpm
```

装完核对：

```sh
rpm -q kernel-opd2413
ls -la /boot/efi/loader/entries/
cmp /usr/lib/modules/7.2.15-<N>.opd2413/vmlinuz /boot/efi/fedora/7.2.15-<N>.opd2413/linux
grep -H ^options /boot/efi/loader/entries/fedora-7.2.15-<N>.opd2413.conf
sha256sum /boot/efi/KSHIM.CHO                # 应与安装前完全一致
filefrag /boot/efi/KSHIM.CHO                 # 必须保持 1 extent found
```

## 一次性启动验证与固化

用主机端脚本执行一次性启动测试（会自动 `boot-select next`，若新内核进到用户态，`opd2413-boot-restore.service` 会立刻把 `loader.conf` 恢复回旧的默认项）：

```sh
tools/tablet-reboot.py --entry fedora-7.2.15-<N>.opd2413.conf
```

> 若新内核在挂上根分区之前就发生复位，它不会触发自动恢复，会反复重试；此时开机在 kShimC 菜单选 **"Fedora boot menu"**，在 systemd-boot 菜单里选旧内核即可回退。

新内核上线后核对：

```sh
uname -r                                     # 应为 7.2.15-<N>.opd2413
systemctl is-system-running                  # running
systemctl --failed
getenforce                                   # Enforcing
ausearch -m AVC,USER_AVC,SELINUX_ERR -ts boot
journalctl -b -p err -k
```

按本次改动涉及的硬件/功能完成实机验收（显示、触控、键盘、音频、Wi-Fi/蓝牙、休眠唤醒及对应专项测试）后，将新内核固化为默认启动项，并在插电状态下做一次冷启动复查（kShimC 10 秒倒计时自动进入默认项）：

```sh
/usr/libexec/opd2413/boot-select default fedora-7.2.15-<N>.opd2413.conf
/usr/libexec/opd2413/boot-select status      # 确认 loader_default = booted_entry，pending_next: null
```

结果记入 [WORKLOG.md](WORKLOG.md)、[STATUS.md](STATUS.md) 与 [../kernel/opd2413-7.2/README.md](../kernel/opd2413-7.2/README.md)。

## 改启动参数或 `/etc/modprobe.d`

`/etc/kernel/cmdline` 只在 `kernel-install` 生成条目时写入，`/etc/modprobe.d` 变更也需重建 initramfs 才会在早期启动阶段生效。修改后对需要的已装内核重新执行：

```sh
for k in $(ls /usr/lib/modules); do kernel-install add "$k" "/usr/lib/modules/$k/vmlinuz"; done
grep -H ^options /boot/efi/loader/entries/fedora-*.conf
```

每个内核约 1 分钟；改完后需冷启动验证。

## 回滚

- **临时**：开机在 kShimC 选 **"Fedora boot menu"** → 在 systemd-boot 菜单选旧内核。进入系统后执行 `boot-select kshim Fedora` 恢复直启。
- **长期**：进入正常内核后先 `boot-select default "fedora-$(uname -r).conf"`，再 `dnf remove kernel-opd2413-<坏的版本>` 卸载问题内核并释放 ESP 空间。
- **回滚全部设备包**：`out/rpms/` 与 `out/rpmbuild/RPMS/` 保留构建产物，可随时 `dnf downgrade` 或 `rpm -Uvh --oldpackage` 回退。
