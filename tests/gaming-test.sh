#!/usr/bin/env bash
# Offline tests for opd2413-gaming (opd-game + opd-power + gamemode + tools).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OPD_GAME="${ROOT}/packaging/opd2413-gaming/src/bin/opd-game"
OPD_GAMING="${ROOT}/packaging/opd2413-gaming/src/bin/opd-gaming"
OPD_POWER="${ROOT}/packaging/opd2413-gaming/src/bin/opd-power"
STEAM_BIN="${ROOT}/packaging/opd2413-gaming/src/bin/steam"
SESSION_SELECT="${ROOT}/packaging/opd2413-gaming/src/bin/steamos-session-select"
GAMEMODE_SESSION="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-gamemode-session"
GAMEMODE_STEAM="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-gamemode-steam"
GAMEMODE_RESTORE_POWER="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-gamemode-restore-power"
GAMEMODE_BT_SYNC="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-gamemode-bt-sync"
GAMEMODE_HOTKEYS="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-gamemode-hotkeys"
GAMEMODE_TOUCHD="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-gamemode-touchd"
PRIV_WRITE="${ROOT}/packaging/opd2413-gaming/src/bin/steamos-priv-write"
SESSION_SWITCH="${ROOT}/packaging/opd2413-gaming/src/libexec/opd-session-switch"
TURNIP_INST="${ROOT}/tools/gaming/install-turnip-arm.py"
PROTON_INST="${ROOT}/tools/gaming/install-proton-arm.py"

bash -n "${OPD_GAME}"
bash -n "${STEAM_BIN}"
bash -n "${SESSION_SELECT}"
bash -n "${GAMEMODE_SESSION}"
bash -n "${GAMEMODE_STEAM}"
bash -n "${GAMEMODE_RESTORE_POWER}"
bash -n "${SESSION_SWITCH}"
python3 -m py_compile "${OPD_POWER}" "${OPD_GAMING}" "${GAMEMODE_BT_SYNC}" "${TURNIP_INST}" "${PROTON_INST}"

# Isolate host user config during offline opd-game assertions
export OPD_GAMING_CONF=/dev/null

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Fake standalone Turnip dir for deterministic --turnip auto/system/variant tests
FAKE_TURNIP="${TMP}/turnip"
mkdir -p "${FAKE_TURNIP}/armada-turnip-v0.2.2" "${FAKE_TURNIP}/dd-turnip-v1.7.0"
echo '{}' > "${FAKE_TURNIP}/armada-turnip-v0.2.2/icd.aarch64.json"
echo '{}' > "${FAKE_TURNIP}/dd-turnip-v1.7.0/icd.aarch64.json"
ln -s "armada-turnip-v0.2.2" "${FAKE_TURNIP}/default"

# 1. opd-game presets & flags (--dry-run)
out="$(OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run -- echo hi)"
grep -q '^PRESET=balanced$' <<<"$out"
grep -q '^TURNIP_MODE=auto$' <<<"$out"
grep -q '^SCALER=sgsr$' <<<"$out"
grep -q '^PROTON_USE_NTSYNC=1$' <<<"$out"
grep -q '^PULSE_LATENCY_MSEC=60$' <<<"$out"
grep -q '^WINE_D3D_CONFIG=renderer=vulkan$' <<<"$out"
grep -q '^MESA_GLSL_CACHE_MAX_SIZE=8G$' <<<"$out"
grep -q '^DXVK_HUD=none$' <<<"$out"
grep -q '^FEX_X87REDUCEDPRECISION=1$' <<<"$out"
grep -q '^FEX_VECTORTSOENABLED=0$' <<<"$out"
grep -q '^FEX_MEMCPYSETTSOENABLED=0$' <<<"$out"
grep -q '^FEX_HALFBARRIERTSOENABLED=1$' <<<"$out"
grep -q '^UCLAMP_MIN=256$' <<<"$out"
grep -q "^VK_DRIVER_FILES=${FAKE_TURNIP}/default/icd.aarch64.json:/usr/share/vulkan/icd.d/freedreno_icd.x86_64.json:/usr/share/vulkan/icd.d/freedreno_icd.i686.json$" <<<"$out"

out="$(OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run --turnip system -- echo hi)"
grep -q '^VK_DRIVER_FILES=$' <<<"$out"
grep -q '^VKD3D_SHADER_CACHE_PATH=$' <<<"$out"

out="$(OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" STEAM_COMPAT_SHADER_PATH="/tmp/sc" "${OPD_GAME}" --dry-run --turnip dd-turnip-v1.7.0 --present-mode immediate --cores perf --nice -5 -- echo hi)"
grep -q "^VK_DRIVER_FILES=${FAKE_TURNIP}/dd-turnip-v1.7.0/icd.aarch64.json:" <<<"$out"
grep -q '^VKD3D_SHADER_CACHE_PATH=/tmp/sc/vkd3d-' <<<"$out"
grep -q '^MESA_VK_WSI_PRESENT_MODE=immediate$' <<<"$out"
grep -q '^CORES=0-5$' <<<"$out"
grep -q '^WINE_CPU_TOPOLOGY=6:0,1,2,3,4,5$' <<<"$out"
grep -q '^NICE_VAL=-5$' <<<"$out"

out="$(OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run --gamescope --res 1696x1200 --fps 60 --vk-icd /tmp/tu.json --log-perf /tmp/mh_test --wayland --no-smc --dx12-opt --fps-limit 40 --uclamp 224 fastest -- echo hi)"
grep -q '^PRESET=fastest$' <<<"$out"
grep -q '^MESA_SHADER_CACHE_MAX_SIZE=8G$' <<<"$out"
grep -q '^FEX_MULTIBLOCK=1$' <<<"$out"
grep -q '^FEX_TSOENABLED=0$' <<<"$out"
grep -q '^FEX_VECTORTSOENABLED=0$' <<<"$out"
grep -q '^FEX_MEMCPYSETTSOENABLED=0$' <<<"$out"
grep -q '^FEX_HALFBARRIERTSOENABLED=0$' <<<"$out"
grep -q '^FEX_PROFILESTATS=0$' <<<"$out"
grep -q '^FEX_STRICTINPROCESSSPLITLOCKS=0$' <<<"$out"
grep -q '^FEX_SMCCHECKS=none$' <<<"$out"
grep -q '^PROTON_VKD3D_LOWLATENCY=1$' <<<"$out"
grep -q '^VKD3D_CONFIG=nodxr$' <<<"$out"
grep -q '^VKD3D_FRAME_RATE=40$' <<<"$out"
grep -q '^DXVK_FRAME_RATE=40$' <<<"$out"
grep -q '^PROTON_ENABLE_WAYLAND=1$' <<<"$out"
grep -q '^DISABLE_WINE_WAYLAND_STEAM_OVERLAY_LAYER=1$' <<<"$out"
grep -q '^GAMESCOPE_FORCE_VULKAN_REALTIME=1$' <<<"$out"
grep -q '^MANGOHUD_CONFIG=output_folder=/tmp/mh_test,' <<<"$out"
grep -q '^UCLAMP_MIN=224$' <<<"$out"
grep -q '^VK_DRIVER_FILES=/tmp/tu.json$' <<<"$out"
grep -q 'gamescope -W 3392 -H 2400 -w 1696 -h 1200 -f -F sgsr -r 60 -- ' <<<"$out"

out="$(env -u VKD3D_CONFIG -u PROTON_VKD3D_LOWLATENCY OPD_POWER_PROFILE_OVERRIDE=balanced "${OPD_GAME}" --dry-run compat -- echo hi)"
grep -q '^FEX_MULTIBLOCK=0$' <<<"$out"
grep -q '^FEX_SMCCHECKS=$' <<<"$out"
grep -q '^FEX_TSOENABLED=1$' <<<"$out"
grep -q '^FEX_VECTORTSOENABLED=1$' <<<"$out"
grep -q '^FEX_MEMCPYSETTSOENABLED=1$' <<<"$out"
grep -q '^FEX_HALFBARRIERTSOENABLED=1$' <<<"$out"
grep -q '^FEX_STRICTINPROCESSSPLITLOCKS=1$' <<<"$out"
grep -q '^FEX_X87REDUCEDPRECISION=0$' <<<"$out"

# Inherited global defaults must be stripped by compat and --no-dx12-opt
out="$(VKD3D_CONFIG=nodxr PROTON_VKD3D_LOWLATENCY=1 FEX_SMCCHECKS=none OPD_POWER_PROFILE_OVERRIDE=performance "${OPD_GAME}" --dry-run compat -- echo hi)"
grep -q '^FEX_MULTIBLOCK=0$' <<<"$out"
grep -q '^FEX_SMCCHECKS=$' <<<"$out"
grep -q '^PROTON_VKD3D_LOWLATENCY=$' <<<"$out"
grep -q '^VKD3D_CONFIG=$' <<<"$out"

out="$(VKD3D_CONFIG=nodxr,dxr11 PROTON_VKD3D_LOWLATENCY=1 OPD_POWER_PROFILE_OVERRIDE=performance "${OPD_GAME}" --dry-run --no-dx12-opt -- echo hi)"
grep -q '^PROTON_VKD3D_LOWLATENCY=$' <<<"$out"
grep -q '^VKD3D_CONFIG=dxr11$' <<<"$out"

# 1b. KDE power profile integration in opd-game
out="$(env -u VKD3D_CONFIG -u PROTON_VKD3D_LOWLATENCY OPD_POWER_PROFILE_OVERRIDE=performance "${OPD_GAME}" --dry-run -- echo hi)"
grep -q '^KDE_POWER_PROFILE=performance$' <<<"$out"
grep -q '^PRESET=fast$' <<<"$out"
grep -q '^UCLAMP_MIN=1024$' <<<"$out"
grep -q '^PROTON_VKD3D_LOWLATENCY=1$' <<<"$out"
grep -q '^VKD3D_CONFIG=nodxr$' <<<"$out"

out="$(env -u VKD3D_CONFIG -u PROTON_VKD3D_LOWLATENCY OPD_POWER_PROFILE_OVERRIDE=balanced "${OPD_GAME}" --dry-run -- echo hi)"
grep -q '^KDE_POWER_PROFILE=balanced$' <<<"$out"
grep -q '^PRESET=balanced$' <<<"$out"
grep -q '^UCLAMP_MIN=256$' <<<"$out"
grep -q '^VKD3D_CONFIG=$' <<<"$out"

out="$(env -u VKD3D_CONFIG -u PROTON_VKD3D_LOWLATENCY OPD_POWER_PROFILE_OVERRIDE=performance "${OPD_GAME}" --dry-run compat -- echo hi)"
grep -q '^PRESET=compat$' <<<"$out"
grep -q '^VKD3D_CONFIG=$' <<<"$out"

out="$(env -u VKD3D_CONFIG -u PROTON_VKD3D_LOWLATENCY OPD_POWER_PROFILE_OVERRIDE=performance "${OPD_GAME}" --dry-run --no-dx12-opt -- echo hi)"
grep -q '^PRESET=fast$' <<<"$out"
grep -q '^VKD3D_CONFIG=$' <<<"$out"

# 1b2. Universal safe FEX/Proton/VKD3D defaults in environment.d & Game Mode
ENV_CONF="${ROOT}/packaging/opd2413-gaming/src/environment.d/61-opd2413-gaming.conf"
for cfg in "${ENV_CONF}" "${GAMEMODE_SESSION}"; do
    grep -q 'PROTON_USE_NTSYNC' "$cfg"
    grep -q 'PROTON_VKD3D_LOWLATENCY' "$cfg"
    grep -q 'VKD3D_CONFIG' "$cfg"
    grep -q 'nodxr' "$cfg"
    grep -q 'FEX_HALFBARRIERTSOENABLED' "$cfg"
    grep -q 'FEX_VECTORTSOENABLED' "$cfg"
    grep -q 'FEX_MEMCPYSETTSOENABLED' "$cfg"
    ! grep -q 'FEX_TSOENABLED=0' "$cfg"
    ! grep -q 'FEX_SMCCHECKS=none' "$cfg"
done
! grep -q 'PULSE_LATENCY_MSEC' "${ENV_CONF}"
! grep -q 'VK_DRIVER_FILES' "${ENV_CONF}"

# 1c. Validate tuned profile overrides (fanless-safe schedutil + exact caps)
python3 - "${ROOT}/packaging/opd2413-gaming/src/tuned" <<'PYEOF'
import configparser
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
for name in ("throughput-performance", "balanced", "powersave"):
    conf_path = root / name / "tuned.conf"
    cp = configparser.ConfigParser()
    cp.optionxform = str
    assert cp.read(conf_path), f"failed to read {conf_path}"
    assert cp.get("cpu", "governor") == "schedutil", f"{name} must keep schedutil"
    assert "vm" not in cp, f"{name} must not override vm section"
    assert cp.has_section("sysctl") and set(cp.options("sysctl")) == {"kernel.sched_energy_aware"}, (
        f"{name} sysctl section must only manage kernel.sched_energy_aware"
    )
    expected_eas = "1" if name == "powersave" else "0"
    assert cp.get("sysctl", "kernel.sched_energy_aware") == expected_eas

tp = configparser.ConfigParser()
tp.optionxform = str
tp.read(root / "throughput-performance" / "tuned.conf")
assert tp.get("sysfs", "/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq") == "3321600"
assert tp.get("sysfs", "/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq") == "3513600"
assert tp.get("sysfs", "/sys/class/devfreq/3d00000.gpu/max_freq") == "1100000000"
assert tp.get("sysfs", "/sys/class/devfreq/3d00000.gpu/min_freq") == "660000000"
assert tp.get("sysfs", "/sys/class/devfreq/1d84000.ufs/governor") == "simple_ondemand"
assert tp.get("sysfs", "/sys/class/devfreq/1d84000.ufs/polling_interval") == "20"
assert tp.get("sysfs", "/sys/bus/platform/devices/1d84000.ufs/clkscale_enable") == "0"

bp = configparser.ConfigParser()
bp.optionxform = str
bp.read(root / "balanced" / "tuned.conf")
assert bp.get("sysfs", "/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq") == "2745600"
assert bp.get("sysfs", "/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq") == "3072000"
assert bp.get("sysfs", "/sys/class/devfreq/3d00000.gpu/max_freq") == "1100000000"
assert bp.get("sysfs", "/sys/class/devfreq/3d00000.gpu/min_freq") == "443000000"
assert bp.get("sysfs", "/sys/class/devfreq/1d84000.ufs/governor") == "simple_ondemand"
assert bp.get("sysfs", "/sys/class/devfreq/1d84000.ufs/polling_interval") == "20"
assert bp.get("sysfs", "/sys/bus/platform/devices/1d84000.ufs/clkscale_enable") == "0"

ps = configparser.ConfigParser()
ps.optionxform = str
ps.read(root / "powersave" / "tuned.conf")
assert ps.get("sysfs", "/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq") == "3532800"
assert ps.get("sysfs", "/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq") == "2841600"
assert ps.get("sysfs", "/sys/class/devfreq/3d00000.gpu/min_freq") == "160000000"
assert ps.get("sysfs", "/sys/class/devfreq/3d00000.gpu/max_freq") == "832000000"
assert ps.get("sysfs", "/sys/class/devfreq/1d84000.ufs/governor") == "simple_ondemand"
assert ps.get("sysfs", "/sys/class/devfreq/1d84000.ufs/polling_interval") == "20"
assert ps.get("sysfs", "/sys/bus/platform/devices/1d84000.ufs/clkscale_enable") == "1"
PYEOF

# 1d. Validate memory/zram/UFS config files
grep -qx 'vm\.swappiness = 120' "${ROOT}/packaging/opd2413-gaming/src/sysctl/60-opd2413-gaming.conf"
grep -qx 'vm\.vfs_cache_pressure = 50' "${ROOT}/packaging/opd2413-gaming/src/sysctl/60-opd2413-gaming.conf"
grep -q '^w- /sys/class/devfreq/1d84000\.ufs/polling_interval - - - - 20$' "${ROOT}/packaging/opd2413-gaming/src/tmpfiles/60-opd2413-gaming.conf"
grep -qx 'vm\.min_free_kbytes = 131072' "${ROOT}/device/sysctl.d/50-opd2413-mm.conf"
grep -q '^w- /sys/kernel/mm/lru_gen/min_ttl_ms - - - - 1000$' "${ROOT}/device/tmpfiles.d/50-opd2413-mm.conf"
grep -qx 'zram-size = min(ram, 16384)' "${ROOT}/device/systemd/zram-generator.conf.d/90-opd2413.conf"
grep -qx 'compression-algorithm = zstd' "${ROOT}/device/systemd/zram-generator.conf.d/90-opd2413.conf"

# 2. opd-power against a mock sysfs root
mkdir -p \
    "${TMP}/sys/devices/system/cpu/cpufreq/policy0/schedutil" \
    "${TMP}/sys/devices/system/cpu/cpufreq/policy6/schedutil" \
    "${TMP}/sys/devices/system/cpu/cpuidle" \
    "${TMP}/sys/class/devfreq/3d00000.gpu" \
    "${TMP}/sys/class/devfreq/1d84000.ufs" \
    "${TMP}/sys/bus/platform/devices/1d84000.ufs/power_info" \
    "${TMP}/sys/class/thermal/thermal_zone0" \
    "${TMP}/sys/class/thermal/thermal_zone1" \
    "${TMP}/sys/class/power_supply/qcom-battmgr-bat" \
    "${TMP}/proc/sys/kernel" \
    "${TMP}/proc/sys/vm" \
    "${TMP}/proc/sys/net/core" \
    "${TMP}/etc/tuned" \
    "${TMP}/dev"

echo "0 1 2 3 4 5" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/related_cpus"
echo "schedutil" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_governor"
echo "performance schedutil" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors"
echo "384000 1800000 2745600 3072000 3321600 3532800" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_available_frequencies"
echo "384000" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq"
echo "3532800" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq"
echo "3532800" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/cpuinfo_max_freq"
echo "1800000" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq"
echo "45" > "${TMP}/sys/devices/system/cpu/cpufreq/policy0/schedutil/rate_limit_us"

echo "6 7" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/related_cpus"
echo "performance" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_governor"
echo "performance schedutil" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_available_governors"
echo "1017600 2841600 3072000 3283200 3513600 4089600" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_available_frequencies"
echo "1017600" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_min_freq"
echo "4089600" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq"
echo "4089600" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/cpuinfo_max_freq"
echo "2841600" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_cur_freq"
echo "45" > "${TMP}/sys/devices/system/cpu/cpufreq/policy6/schedutil/rate_limit_us"

echo "teo" > "${TMP}/sys/devices/system/cpu/cpuidle/current_governor"
echo "menu teo" > "${TMP}/sys/devices/system/cpu/cpuidle/available_governors"

echo "simple_ondemand" > "${TMP}/sys/class/devfreq/3d00000.gpu/governor"
echo "50" > "${TMP}/sys/class/devfreq/3d00000.gpu/polling_interval"
echo "160000000 443000000 660000000 832000000 900000000 1100000000" > "${TMP}/sys/class/devfreq/3d00000.gpu/available_frequencies"
echo "160000000" > "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq"
echo "1100000000" > "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq"
echo "160000000" > "${TMP}/sys/class/devfreq/3d00000.gpu/cur_freq"

echo "simple_ondemand" > "${TMP}/sys/class/devfreq/1d84000.ufs/governor"
echo "userspace performance simple_ondemand" > "${TMP}/sys/class/devfreq/1d84000.ufs/available_governors"
echo "60" > "${TMP}/sys/class/devfreq/1d84000.ufs/polling_interval"
echo "100000000 403000000" > "${TMP}/sys/class/devfreq/1d84000.ufs/available_frequencies"
echo "100000000" > "${TMP}/sys/class/devfreq/1d84000.ufs/min_freq"
echo "403000000" > "${TMP}/sys/class/devfreq/1d84000.ufs/max_freq"
echo "100000000" > "${TMP}/sys/class/devfreq/1d84000.ufs/cur_freq"
echo "1" > "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable"
echo "0" > "${TMP}/sys/bus/platform/devices/1d84000.ufs/wb_on"
echo "HS_GEAR2" > "${TMP}/sys/bus/platform/devices/1d84000.ufs/power_info/gear"

echo "cpu-1-0-0-thermal" > "${TMP}/sys/class/thermal/thermal_zone0/type"
echo "45000" > "${TMP}/sys/class/thermal/thermal_zone0/temp"
echo "gpuss0-thermal" > "${TMP}/sys/class/thermal/thermal_zone1/type"
echo "42000" > "${TMP}/sys/class/thermal/thermal_zone1/temp"

echo "Battery" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/type"
echo "Charging" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/status"
echo "82" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/capacity"
echo "4400000" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/voltage_now"
echo "1000000" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/current_now"
echo "0" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_start_threshold"
echo "100" > "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold"

echo "64" > "${TMP}/proc/sys/kernel/sched_util_clamp_min_rt_default"
echo "60" > "${TMP}/proc/sys/vm/swappiness"
echo "0" > "${TMP}/proc/sys/vm/watermark_boost_factor"
echo "2147483642" > "${TMP}/proc/sys/vm/max_map_count"
echo "268435456" > "${TMP}/proc/sys/vm/dirty_bytes"
echo "67108864" > "${TMP}/proc/sys/vm/dirty_background_bytes"
echo "33554432" > "${TMP}/proc/sys/net/core/rmem_max"
echo "throughput-performance" > "${TMP}/etc/tuned/active_profile"
touch "${TMP}/dev/ntsync"

# Fanless safety: canonical 3 profiles must keep policy6 on schedutil
python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile performance >/dev/null
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_governor")" = "schedutil"
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq")" = "3321600"
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "3513600"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/polling_interval")" = "16"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq")" = "660000000"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "1100000000"
test "$(cat "${TMP}/sys/class/devfreq/1d84000.ufs/governor")" = "simple_ondemand"
test "$(cat "${TMP}/sys/class/devfreq/1d84000.ufs/polling_interval")" = "20"
test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "0"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile balanced >/dev/null
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq")" = "2745600"
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "3072000"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq")" = "443000000"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "1100000000"
test "$(cat "${TMP}/sys/class/devfreq/1d84000.ufs/governor")" = "simple_ondemand"
test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "0"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile power-saver >/dev/null
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "2841600"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "832000000"
test "$(cat "${TMP}/sys/class/devfreq/1d84000.ufs/governor")" = "simple_ondemand"
test "$(cat "${TMP}/sys/class/devfreq/1d84000.ufs/polling_interval")" = "20"
test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "1"

# Legacy profile aliases map cleanly onto the 3 canonical profiles
python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile silent >/dev/null
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "2841600"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "832000000"
test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "1"

for legacy_bal in gaming gaming-cool sustained; do
    python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile "${legacy_bal}" >/dev/null
    test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq")" = "2745600"
    test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "3072000"
    test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq")" = "443000000"
    test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "1100000000"
    test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "0"
done

python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile extreme >/dev/null
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_governor")" = "schedutil"
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq")" = "3321600"
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "3513600"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq")" = "660000000"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "1100000000"
test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "0"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" gpu-clock 830 >/dev/null
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq")" = "832000000"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "832000000"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" gpu-clock auto >/dev/null
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/min_freq")" = "160000000"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "1100000000"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" bypass on >/dev/null
test "$(cat "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_start_threshold")" = "81"
test "$(cat "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold")" = "82"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" bypass on --level 40 >/dev/null
test "$(cat "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_start_threshold")" = "54"
test "$(cat "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold")" = "55"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" bypass off >/dev/null
test "$(cat "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_start_threshold")" = "0"
test "$(cat "${TMP}/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold")" = "100"

python3 "${OPD_POWER}" --sysfs-root "${TMP}" status --json | grep -q '"ntsync_present": true'
python3 "${OPD_POWER}" --sysfs-root "${TMP}" status --json | grep -q '"max_map_count": "2147483642"'
python3 "${OPD_POWER}" --sysfs-root "${TMP}" status --json | grep -q '"kde_profile": "performance"'
python3 "${OPD_POWER}" --sysfs-root "${TMP}" status --json | grep -q '"device": "1d84000.ufs"'
python3 "${OPD_POWER}" --sysfs-root "${TMP}" status | grep -q '^UFS (1d84000.ufs): .*clkscale=0 HS_GEAR2 wb=0$'

# 3. Game Mode outer gamescope / mangohud / webhelper guards & steamos-session-select
FAKE_OVERLAY="${TMP}/gameoverlayrenderer.so"
: > "${FAKE_OVERLAY}"

# Verify ARM64 gameoverlayrenderer preload and Game Mode --present-mode behavior
out="$(env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 DISABLE_GAMESCOPE_WSI=0 SteamAppId=1245620 OPD_STEAM_ARM64_OVERLAY_SO="${FAKE_OVERLAY}" "${OPD_GAME}" --dry-run --present-mode mailbox -- echo hi)"
grep -q "^LD_PRELOAD=${FAKE_OVERLAY}$" <<<"$out"
grep -q '^MESA_VK_WSI_PRESENT_MODE=$' <<<"$out"
out="$(env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 DISABLE_GAMESCOPE_WSI=1 SteamAppId=1245620 OPD_STEAM_ARM64_OVERLAY_SO="${FAKE_OVERLAY}" "${OPD_GAME}" --dry-run --present-mode mailbox -- echo hi)"
grep -q "^LD_PRELOAD=${FAKE_OVERLAY}$" <<<"$out"
grep -q '^MESA_VK_WSI_PRESENT_MODE=mailbox$' <<<"$out"
err_out="$(env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 DISABLE_GAMESCOPE_WSI=1 SteamAppId=1245620 OPD_STEAM_ARM64_OVERLAY_SO="${FAKE_OVERLAY}" "${OPD_GAME}" -- true 2>&1 >/dev/null)"
grep -q 'opd-game: gamemode env: .* wsi=disabled ' <<<"$err_out"

out="$(env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 SteamAppId=1245620 OPD_STEAM_ARM64_OVERLAY_SO="${FAKE_OVERLAY}" LD_PRELOAD="/tmp/existing.so:${FAKE_OVERLAY}" "${OPD_GAME}" --dry-run --present-mode mailbox -- echo hi)"
grep -q "^LD_PRELOAD=/tmp/existing\.so:${FAKE_OVERLAY}$" <<<"$out"
grep -q '^MESA_VK_WSI_PRESENT_MODE=$' <<<"$out"

out="$(env -u GAMESCOPE_WAYLAND_DISPLAY -u OPD_GAMEMODE_SESSION OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run --present-mode mailbox -- echo hi)"
grep -q '^MESA_VK_WSI_PRESENT_MODE=mailbox$' <<<"$out"

out="$(env -u OPD_GAMEMODE_SESSION OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" GAMESCOPE_WAYLAND_DISPLAY=gamescope-0 "${OPD_GAME}" --dry-run --gamescope --mangohud -- echo hi)"
grep -q '^IN_OUTER_GAMESCOPE=1$' <<<"$out"
grep -q '^DISABLE_WEBHELPER_ACQUIRE_RETRY=1$' <<<"$out"
! grep -q '^EXEC: .*gamescope ' <<<"$out"

out="$(env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 OPD_GAMEMODE_STATE_DIR="${TMP}/gm_state" MANGOHUD_CONFIGFILE="${TMP}/gm_state/mangohud-config" "${OPD_GAME}" --dry-run --gamescope --mangohud -- echo hi)"
grep -q '^IN_OUTER_GAMESCOPE=1$' <<<"$out"
grep -q '^DISABLE_WEBHELPER_ACQUIRE_RETRY=1$' <<<"$out"
grep -q '^MANGOHUD=1$' <<<"$out"
grep -q '^MANGOHUD_CONFIGFILE=$' <<<"$out"
! grep -q '^EXEC: .*gamescope ' <<<"$out"
grep -q '^EXEC: .*mangohud echo hi$' <<<"$out"

out="$(env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 MANGOHUD_CONFIGFILE="/tmp/my-custom.conf" "${OPD_GAME}" --dry-run --mangohud -- echo hi)"
grep -q '^MANGOHUD=1$' <<<"$out"
grep -q '^MANGOHUD_CONFIGFILE=/tmp/my-custom\.conf$' <<<"$out"

FAKE_HOME="${TMP}/fake_home"
mkdir -p "${FAKE_HOME}/.local/bin"
printf '#!/usr/bin/env bash\nexec "$@"\n' > "${FAKE_HOME}/.local/bin/mangohud"
chmod +x "${FAKE_HOME}/.local/bin/mangohud"
out="$(HOME="${FAKE_HOME}" env -u GAMESCOPE_WAYLAND_DISPLAY OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 "${OPD_GAME}" --dry-run --mangohud -- echo hi)"
grep -q "^EXEC: .*/fake_home/\.local/bin/mangohud echo hi$" <<<"$out"

out="$(env -u GAMESCOPE_WAYLAND_DISPLAY -u OPD_GAMEMODE_SESSION OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run --gamescope --mangohud -- echo hi)"
grep -q '^IN_OUTER_GAMESCOPE=0$' <<<"$out"
grep -q '^DISABLE_WEBHELPER_ACQUIRE_RETRY=1$' <<<"$out"
grep -q '^MANGOHUD=1$' <<<"$out"
grep -q 'gamescope -W 3392 -H 2400 -w 1696 -h 1200 -f -F sgsr -- ' <<<"$out"

GM_TMP="${TMP}/gm"
mkdir -p "${GM_TMP}"
sleep 15 &
dummy_pid=$!
printf '%s\n' "${dummy_pid}" > "${GM_TMP}/steam-wrapper.pid"
OPD_GAMEMODE_STATE_DIR="${GM_TMP}" OPD_SESSION_SELECT_NO_STEAM_SHUTDOWN=1 OPD_SESSION_SELECT_NO_PKEXEC=1 "${SESSION_SELECT}" desktop
wait "${dummy_pid}" 2>/dev/null || true
test -f "${GM_TMP}/exit.flag"
! kill -0 "${dummy_pid}" 2>/dev/null
rc=0
"${SESSION_SELECT}" bogus 2>/dev/null || rc=$?
test "${rc}" -eq 2

grep -q '^export DISABLE_GAMESCOPE_WSI="\${DISABLE_GAMESCOPE_WSI:-1}"$' "${GAMEMODE_SESSION}"
grep -q '^export vk_xwayland_wait_ready=false$' "${GAMEMODE_SESSION}"
grep -q '^ulimit -c 0 ' "${GAMEMODE_SESSION}"
grep -q '^export GAMESCOPE_DISABLE_ASYNC_FLIPS=1$' "${GAMEMODE_SESSION}"
grep -q '^export GAMESCOPE_ZENITY_DISABLE=1$' "${GAMEMODE_SESSION}"
grep -q '^export SteamDeck=1$' "${GAMEMODE_SESSION}"
grep -q '^export DISABLE_WEBHELPER_ACQUIRE_RETRY=1$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_GAMESCOPE_HDR_SUPPORTED=0$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_GAMESCOPE_VRR_SUPPORTED=0$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_GAMESCOPE_TEARING_SUPPORTED=0$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_GAMESCOPE_HAS_TEARING_SUPPORT=0$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_GAMESCOPE_DYNAMIC_REFRESH_IN_STEAM_SUPPORTED=0$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_USE_DYNAMIC_VRS=0$' "${GAMEMODE_SESSION}"
grep -q 'unset STEAM_DISPLAY_REFRESH_LIMITS' "${GAMEMODE_SESSION}"
grep -q 'STEAM_USE_MANGOAPP=1' "${GAMEMODE_SESSION}"
grep -q '\${HOME}/\.local/bin' "${GAMEMODE_SESSION}"
test "$(grep -n '\${HOME}/\.local/bin' "${GAMEMODE_SESSION}" | head -n1 | cut -d: -f1)" -lt "$(grep -n 'command -v mangoapp' "${GAMEMODE_SESSION}" | head -n1 | cut -d: -f1)"
bash -n "${ROOT}/tools/gaming/build-mangohud-adreno.sh"
bash -n "${ROOT}/tools/gaming/build-gamescope-opd2413.sh"
grep -q 'systemctl --user unset-environment' "${GAMEMODE_SESSION}"
grep -q 'GAMESCOPE_DISABLE_UBWC_SCANOUT' "${GAMEMODE_SESSION}"
grep -q 'GAMEMODE_FORCE_COMPOSITION' "${GAMEMODE_SESSION}"
grep -q 'GS_ARGS+=(--force-composition)' "${GAMEMODE_SESSION}"
! awk '/^GS_ARGS=\(/,/^\)/' "${GAMEMODE_SESSION}" | grep -q -E '(^|[[:space:]])--disable-layers([[:space:]]|$)'
# Exercise all 3 composition branches via OPD_GAMEMODE_SESSION_DRY_RUN=1
GS_STOCK_BIN="${TMP}/gs_stock"
GS_PATCHED_BIN="${TMP}/gs_patched"
mkdir -p "${GS_STOCK_BIN}" "${GS_PATCHED_BIN}"
printf '#!/bin/sh\n# stock gamescope\n' > "${GS_STOCK_BIN}/gamescope"
printf '#!/bin/sh\n# GAMESCOPE_DISABLE_UBWC_SCANOUT\n' > "${GS_PATCHED_BIN}/gamescope"
chmod +x "${GS_STOCK_BIN}/gamescope" "${GS_PATCHED_BIN}/gamescope"
GS_EMPTY_HOME="${TMP}/gs_empty_home"
mkdir -p "${GS_EMPTY_HOME}"
out="$(env -u OPD_GAMEMODE_FORCE_COMPOSITION -u GAMESCOPE_DISABLE_UBWC_SCANOUT HOME="${GS_EMPTY_HOME}" XDG_RUNTIME_DIR="${TMP}/gs_rt" OPD_GAMING_CONF=/dev/null OPD_GAMEMODE_SESSION_DRY_RUN=1 PATH="${GS_STOCK_BIN}:/usr/bin:/bin" "${GAMEMODE_SESSION}")"
grep -q 'patched_dpu=0 force_composition=1 disable_ubwc=0' <<<"$out"
grep -q -- '-F sgsr' <<<"$out"
grep -q -- '--force-composition' <<<"$out"
out="$(env -u OPD_GAMEMODE_FORCE_COMPOSITION -u GAMESCOPE_DISABLE_UBWC_SCANOUT HOME="${GS_EMPTY_HOME}" XDG_RUNTIME_DIR="${TMP}/gs_rt" OPD_GAMING_CONF=/dev/null OPD_GAMEMODE_SESSION_DRY_RUN=1 PATH="${GS_PATCHED_BIN}:/usr/bin:/bin" "${GAMEMODE_SESSION}")"
grep -q 'patched_dpu=1 force_composition=1 disable_ubwc=0' <<<"$out"
grep -q -- '-F sgsr' <<<"$out"
grep -q -- '--force-composition' <<<"$out"
printf 'GAMEMODE_FORCE_COMPOSITION=0\n' > "${TMP}/gs_direct.conf"
out="$(env -u OPD_GAMEMODE_FORCE_COMPOSITION -u GAMESCOPE_DISABLE_UBWC_SCANOUT HOME="${GS_EMPTY_HOME}" XDG_RUNTIME_DIR="${TMP}/gs_rt" OPD_GAMING_CONF="${TMP}/gs_direct.conf" OPD_GAMEMODE_SESSION_DRY_RUN=1 PATH="${GS_PATCHED_BIN}:/usr/bin:/bin" "${GAMEMODE_SESSION}")"
grep -q 'patched_dpu=1 force_composition=0 disable_ubwc=1' <<<"$out"
grep -q -- '-F linear' <<<"$out"
! grep -q -- '--force-composition' <<<"$out"
grep -q 'CompositeForceGuard' "${GAMEMODE_HOTKEYS}"
grep -q 'GAMESCOPE_COMPOSITE_FORCE' "${GAMEMODE_HOTKEYS}"
python3 -m py_compile "${GAMEMODE_HOTKEYS}"
python3 - "${GAMEMODE_HOTKEYS}" <<'PYEOF'
import importlib.machinery, importlib.util, os, sys
path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("opd_hotkeys_test", path)
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
os.environ["DISPLAY"] = ":99"
os.environ["OPD_GAMEMODE_FORCE_COMPOSITION"] = "0"
g = mod.CompositeForceGuard()
assert not g.enabled, "CompositeForceGuard must disable when OPD_GAMEMODE_FORCE_COMPOSITION=0"
os.environ["OPD_GAMEMODE_FORCE_COMPOSITION"] = "1"
g2 = mod.CompositeForceGuard()
assert g2.enabled, "CompositeForceGuard must enable when OPD_GAMEMODE_FORCE_COMPOSITION=1 and DISPLAY is set"
g3 = mod.CompositeForceGuard(display_name="")
assert not g3.enabled, "CompositeForceGuard must disable when DISPLAY is empty"
PYEOF
grep -q -- '--debug-focus' "${GAMEMODE_SESSION}"
grep -q -- '-S fit' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_ENABLE_VOLUME_HANDLER=1$' "${GAMEMODE_SESSION}"
grep -q '^export STEAM_DISABLE_AUDIO_DEVICE_SWITCHING=1$' "${GAMEMODE_SESSION}"
! awk '/^GS_ARGS=\(/,/^\)/' "${GAMEMODE_SESSION}" | grep -q -E '(^|[[:space:]])(-f|--force-windows-fullscreen)([[:space:]]|$)'
grep -q 'opd2413-gamemode' "${GAMEMODE_SESSION}"
grep -q 'session\.log' "${GAMEMODE_SESSION}"
grep -q 'unset WAYLAND_DISPLAY XDG_SESSION_TYPE' "${GAMEMODE_STEAM}"
grep -q 'cleanup_diag' "${GAMEMODE_STEAM}"
grep -q 'start_hotkeys' "${GAMEMODE_STEAM}"
grep -q 'cleanup_hotkeys' "${GAMEMODE_STEAM}"
grep -q 'GAMESCOPE_STEAM_MAX_HEIGHT' "${GAMEMODE_STEAM}"
grep -q 'XMoveWindow' "${GAMEMODE_STEAM}"
grep -q 'XChangeWindowAttributes' "${GAMEMODE_STEAM}"
grep -q 'OPD_GAMEMODE_FOCUS_FIX' "${GAMEMODE_STEAM}"
grep -q 'OPD_STEAM_BIN' "${GAMEMODE_STEAM}"
for script_path in "${OPD_GAME}" "${SESSION_SELECT}" "${GAMEMODE_SESSION}" "${GAMEMODE_STEAM}" "${SESSION_SWITCH}"; do
    bash -n "${script_path}"
done
grep -q 'gamescope-wl' "${SESSION_SWITCH}"
grep -q 'Seat' "${SESSION_SWITCH}"
grep -q 'Remote' "${SESSION_SWITCH}"
grep -q '/dev/tty1' "${SESSION_SWITCH}"
! grep -qE '(^|[[:space:]])eval([[:space:]]|$)' "${SESSION_SWITCH}"

# 4. One-click plasmalogin switcher + polkit XML + tmpfiles boot cleanup
PL_DIR="${TMP}/plasmalogin.conf.d"
SW_LOG="${TMP}/session-switch.log"
out="$(OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" "${SESSION_SWITCH}" status)"
test "$out" = "none"

: > "${SW_LOG}"
OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" OPD_SESSION_SWITCH_DRY_RUN=1 OPD_SESSION_SWITCH_USER=testuser OPD_SESSION_SWITCH_UID=1000 OPD_SESSION_SWITCH_LOG="${SW_LOG}" "${SESSION_SWITCH}" gamescope
grep -q '^User=testuser$' "${PL_DIR}/90-opd2413-session-switch.conf"
grep -q '^Session=opd2413-gamemode\.desktop$' "${PL_DIR}/90-opd2413-session-switch.conf"
grep -q '^Relogin=false$' "${PL_DIR}/90-opd2413-session-switch.conf"
! grep -q '^Relogin=true$' "${PL_DIR}/90-opd2413-session-switch.conf"
python3 - "${SW_LOG}" "write-conf testuser opd2413-gamemode.desktop" "0" <<'PYEOF'
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
expected_write = sys.argv[2]
expect_stop_gs = sys.argv[3] == "1"
def idx_match(prefix):
    for i, l in enumerate(lines):
        if l.startswith(prefix):
            return i
    raise AssertionError(f"missing {prefix!r} in {lines}")
i_write = lines.index(expected_write)
i_stop_dm = lines.index("system-systemctl stop plasmalogin.service")
i_stop_user = idx_match("user-systemctl stop ")
assert "plasma-kwin_wayland.service" in lines[i_stop_user]
assert "graphical-session.target" in lines[i_stop_user]
i_sessions = lines.index("cleanup-user-sessions")
i_greeter = lines.index("cleanup-greeter")
i_tty1 = lines.index("wait-tty1-free")
i_unset = max(i for i, l in enumerate(lines) if l.startswith("user-systemctl unset-environment WAYLAND_DISPLAY "))
i_start_dm = lines.index("system-systemctl start plasmalogin.service")
if expect_stop_gs:
    i_stop_gs = lines.index("stop-gamescope")
    assert i_write < i_stop_dm < i_stop_user < i_stop_gs < i_sessions < i_greeter < i_tty1 < i_unset < i_start_dm, lines
else:
    assert "stop-gamescope" not in lines, lines
    assert i_write < i_stop_dm < i_stop_user < i_sessions < i_greeter < i_tty1 < i_unset < i_start_dm, lines
assert i_start_dm == len(lines) - 1, lines
PYEOF
OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" "${SESSION_SWITCH}" status | grep -q '^active$'
OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" "${SESSION_SWITCH}" status | grep -q '^Session=opd2413-gamemode\.desktop$'

: > "${SW_LOG}"
OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" OPD_SESSION_SWITCH_DRY_RUN=1 OPD_SESSION_SWITCH_USER=testuser OPD_SESSION_SWITCH_UID=1000 OPD_SESSION_SWITCH_LOG="${SW_LOG}" "${SESSION_SWITCH}" plasma
grep -q '^Session=plasma\.desktop$' "${PL_DIR}/90-opd2413-session-switch.conf"
grep -q '^Relogin=false$' "${PL_DIR}/90-opd2413-session-switch.conf"
! grep -q '^Relogin=true$' "${PL_DIR}/90-opd2413-session-switch.conf"
python3 - "${SW_LOG}" "write-conf testuser plasma.desktop" "1" <<'PYEOF'
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
expected_write = sys.argv[2]
expect_stop_gs = sys.argv[3] == "1"
def idx_match(prefix):
    for i, l in enumerate(lines):
        if l.startswith(prefix):
            return i
    raise AssertionError(f"missing {prefix!r} in {lines}")
i_write = lines.index(expected_write)
i_stop_dm = lines.index("system-systemctl stop plasmalogin.service")
i_stop_user = idx_match("user-systemctl stop ")
assert "plasma-kwin_wayland.service" in lines[i_stop_user]
assert "graphical-session.target" in lines[i_stop_user]
i_sessions = lines.index("cleanup-user-sessions")
i_greeter = lines.index("cleanup-greeter")
i_tty1 = lines.index("wait-tty1-free")
i_unset = max(i for i, l in enumerate(lines) if l.startswith("user-systemctl unset-environment WAYLAND_DISPLAY "))
i_start_dm = lines.index("system-systemctl start plasmalogin.service")
if expect_stop_gs:
    i_stop_gs = lines.index("stop-gamescope")
    assert i_write < i_stop_dm < i_stop_user < i_stop_gs < i_sessions < i_greeter < i_tty1 < i_unset < i_start_dm, lines
else:
    assert "stop-gamescope" not in lines, lines
    assert i_write < i_stop_dm < i_stop_user < i_sessions < i_greeter < i_tty1 < i_unset < i_start_dm, lines
assert i_start_dm == len(lines) - 1, lines
PYEOF

OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" "${SESSION_SWITCH}" clear
test ! -e "${PL_DIR}/90-opd2413-session-switch.conf"
test "$(OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" "${SESSION_SWITCH}" status)" = "none"

rc=0
OPD_PLASMALOGIN_CONF_DIR="${PL_DIR}" "${SESSION_SWITCH}" bogus 2>/dev/null || rc=$?
test "${rc}" -eq 2

python3 -c 'import xml.etree.ElementTree as ET; ET.parse("'"${ROOT}/packaging/opd2413-gaming/src/polkit/org.opd2413.session.policy"'")'
grep -q '^r! /etc/plasmalogin\.conf\.d/90-opd2413-session-switch\.conf$' "${ROOT}/packaging/opd2413-gaming/src/tmpfiles/60-opd2413-gaming.conf"

# 5. BlueZ gamepad tuning config and opd-gamemode-bt-sync
python3 - "${ROOT}/packaging/opd2413-gaming/src/bluetooth/opd2413-main.conf" <<'PYEOF'
import configparser
import sys

cp = configparser.ConfigParser()
cp.optionxform = str
assert cp.read(sys.argv[1]), "failed to read opd2413-main.conf"
assert cp.get("General", "ControllerMode") == "dual"
assert cp.get("General", "FastConnectable") == "true"
assert cp.get("General", "JustWorksRepairing") == "confirm"
assert cp.get("General", "Privacy") == "off"
assert cp.getint("LE", "ScanIntervalAutoConnect") == 60
assert cp.getint("LE", "ScanWindowAutoConnect") == 30
min_ci = cp.getint("LE", "MinConnectionInterval")
max_ci = cp.getint("LE", "MaxConnectionInterval")
lat = cp.getint("LE", "ConnectionLatency")
sup_to = cp.getint("LE", "ConnectionSupervisionTimeout")
assert (min_ci, max_ci, lat, sup_to) == (6, 9, 0, 200)
assert sup_to * 10 > (1 + lat) * max_ci * 1.25 * 2
assert cp.get("GATT", "Cache") == "always"
assert cp.getint("GATT", "Channels") == 1
assert cp.get("Policy", "AutoEnable") == "true"
PYEOF

BT_DROPIN="${ROOT}/packaging/opd2413-gaming/src/systemd-system/bluetooth.service.d/90-opd2413-bluetooth.conf"
grep -qx 'ExecStart=' "${BT_DROPIN}"
grep -qx 'ExecStart=/usr/libexec/bluetooth/bluetoothd -f /etc/bluetooth/opd2413-main.conf' "${BT_DROPIN}"
grep -q '/usr/libexec/opd2413/opd-gamemode-bt-sync' "${GAMEMODE_STEAM}"

BT_TMP="${TMP}/bt_sync"
mkdir -p "${BT_TMP}"

# Case 1: Enabled "0" with multi-line SDL_GamepadBind containing {} inside quotes
cat > "${BT_TMP}/case1.vdf" <<'VDFEOF'
// leading comment
"InstallConfigStore"
{
	"Software"
	{
		"Valve"
		{
			"Steam"
			{
				"SDL_GamepadBind"		"050000005e040000130b000009050000,{test_braces},platform:Linux,
05000000de280000fc11000001000000,Steam Controller,a:b0,"
			}
		}
	}
	"System"
	{
		"Bluetooth"
		{
			"Enabled"		"0"
		}
	}
}
VDFEOF
out="$(OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/case1.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q '(updated)' <<<"$out"
grep -q '"Enabled"[[:space:]]*"1"' "${BT_TMP}/case1.vdf"
grep -q '{test_braces},platform:Linux,' "${BT_TMP}/case1.vdf"
grep -q '^// leading comment$' "${BT_TMP}/case1.vdf"

# Case 2: Already Enabled "1" -> mtime and bytes untouched
python3 - "${BT_TMP}/case1.vdf" "${GAMEMODE_BT_SYNC}" <<'PYEOF'
import os, subprocess, sys, time
p, helper = sys.argv[1], sys.argv[2]
os.utime(p, (1700000000, 1700000000))
before_bytes = open(p, "rb").read()
before_ns = os.stat(p).st_mtime_ns
env = os.environ.copy()
env["OPD_BT_POWERED_OVERRIDE"] = "1"
env["OPD_STEAM_CONFIG_VDF"] = p
res = subprocess.run(["python3", helper], env=env, capture_output=True, text=True, check=True)
assert "unchanged" in res.stdout
assert os.stat(p).st_mtime_ns == before_ns
assert open(p, "rb").read() == before_bytes
PYEOF

# Case 3: Missing System section -> inserts System.Bluetooth.Enabled=1 and is idempotent
cat > "${BT_TMP}/case3.vdf" <<'VDFEOF'
"InstallConfigStore"
{
	"WebStorage"
	{
		"continuously_render_store"		"false"
	}
}
VDFEOF
out="$(OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/case3.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q '(inserted-system)' <<<"$out"
out2="$(OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/case3.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q 'unchanged' <<<"$out2"

# Case 4: Existing System without Bluetooth -> inserts Bluetooth inside System keeping siblings
cat > "${BT_TMP}/case4.vdf" <<'VDFEOF'
"InstallConfigStore"
{
	"System"
	{
		"Display"
		{
			"Scale"		"1"
		}
	}
}
VDFEOF
out="$(OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/case4.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q '(inserted-bluetooth)' <<<"$out"
grep -q '"Scale"[[:space:]]*"1"' "${BT_TMP}/case4.vdf"
out2="$(OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/case4.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q 'unchanged' <<<"$out2"

# Case 5: BT off -> leaves Enabled "0" untouched
sed -i 's/"1"/"0"/' "${BT_TMP}/case1.vdf"
out="$(OPD_BT_POWERED_OVERRIDE=0 OPD_STEAM_CONFIG_VDF="${BT_TMP}/case1.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q 'bluetooth off' <<<"$out"
grep -q '"Enabled"[[:space:]]*"0"' "${BT_TMP}/case1.vdf"

# Case 6: Missing file and malformed VDF -> exit 0 without modifying malformed input
out="$(OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/nonexistent.vdf" python3 "${GAMEMODE_BT_SYNC}")"
grep -q 'not present' <<<"$out"
printf '"InstallConfigStore"\n{\n\t"Broken"\n' > "${BT_TMP}/malformed.vdf"
OPD_BT_POWERED_OVERRIDE=1 OPD_STEAM_CONFIG_VDF="${BT_TMP}/malformed.vdf" python3 "${GAMEMODE_BT_SYNC}" 2>"${BT_TMP}/mal.err"
grep -q 'malformed' "${BT_TMP}/mal.err"
test "$(wc -l < "${BT_TMP}/malformed.vdf")" -eq 3

# 6. Xbox Bluetooth hidraw uaccess udev rule and RPM spec wiring
XBOX_UDEV="${ROOT}/packaging/opd2413-gaming/src/udev/60-opd2413-xbox-hidraw.rules"
GAMING_SPEC="${ROOT}/packaging/opd2413-gaming/opd2413-gaming.spec"
test -f "${XBOX_UDEV}"
grep -q '0005:045E:0B13\.\*' "${XBOX_UDEV}"
grep -q 'DRIVERS=="xpadneo"' "${XBOX_UDEV}"
grep -q 'TAG+="uaccess"' "${XBOX_UDEV}"
if command -v udevadm >/dev/null 2>&1; then
    udevadm verify --no-style "${XBOX_UDEV}" >/dev/null 2>&1 || udevadm verify "${XBOX_UDEV}"
fi
grep -q '60-opd2413-xbox-hidraw\.rules' "${GAMING_SPEC}"
grep -q 'opd-gamemode-hotkeys' "${GAMING_SPEC}"
grep -q 'opd-gamemode-touchd' "${GAMING_SPEC}"
grep -q 'opd2413-gamemode-touch\.socket' "${GAMING_SPEC}"
grep -q 'opd2413-gamemode-touch\.service' "${GAMING_SPEC}"
grep -q 'steamos-priv-write' "${GAMING_SPEC}"

TOUCH_SOCK_UNIT="${ROOT}/packaging/opd2413-gaming/src/systemd-system/opd2413-gamemode-touch.socket"
TOUCH_SVC_UNIT="${ROOT}/packaging/opd2413-gaming/src/systemd-system/opd2413-gamemode-touch.service"
test -f "${TOUCH_SOCK_UNIT}"
test -f "${TOUCH_SVC_UNIT}"
grep -q '^ListenStream=/run/opd2413-gamemode-touch\.sock$' "${TOUCH_SOCK_UNIT}"
grep -q '^ExecStart=/usr/libexec/opd2413/opd-gamemode-touchd$' "${TOUCH_SVC_UNIT}"

# 7. steamos-priv-write, opd-gamemode-hotkeys, opd-gamemode-steam & opd-gamemode-touchd offline checks
bash -n "${PRIV_WRITE}"
bash -n "${GAMEMODE_STEAM}"
grep -q 'set_steam_xwayland_mode' "${GAMEMODE_STEAM}"
grep -q 'GAMESCOPE_XWAYLAND_MODE_CONTROL' "${GAMEMODE_STEAM}"
python3 -m py_compile "${GAMEMODE_HOTKEYS}" "${GAMEMODE_TOUCHD}"
python3 "${GAMEMODE_TOUCHD}" --self-test | grep -q 'PASS: opd-gamemode-touchd'

for bad_args in \
    "/etc/passwd 100" \
    "/sys/class/backlight/../power/state 100" \
    "/sys/class/leds/kbd/brightness 100" \
    "/sys/class/backlight/backlight/brightness abc"
do
    set -- $bad_args
    set +e
    "${PRIV_WRITE}" "$1" "$2" >/dev/null 2>&1
    rc=$?
    set -e
    test "${rc}" -ne 0
done

HK_TMP="${TMP}/hotkeys"
HK_BIN="${HK_TMP}/bin"
HK_BL="${HK_TMP}/bl"
HK_STATE="${HK_TMP}/state"
mkdir -p "${HK_BIN}" "${HK_BL}" "${HK_STATE}"
HK_LOG="${HK_TMP}/calls.log"
HK_PLAY_LOG="${HK_TMP}/play.log"
HK_SOUND="${HK_TMP}/chime.wav"
: > "${HK_LOG}"
: > "${HK_PLAY_LOG}"
: > "${HK_SOUND}"
printf '0.50\n' > "${HK_STATE}/vol"
printf '0\n' > "${HK_STATE}/mute"

cat > "${HK_BIN}/wpctl" <<EOF
#!/usr/bin/env bash
echo "wpctl \$*" >> "${HK_LOG}"
case "\$1 \$2" in
    "get-volume @DEFAULT_AUDIO_SINK@")
        v=\$(cat "${HK_STATE}/vol")
        m=\$(cat "${HK_STATE}/mute")
        if [[ "\$m" == "1" ]]; then
            echo "Volume: \${v} [MUTED]"
        else
            echo "Volume: \${v}"
        fi
        ;;
    "set-volume @DEFAULT_AUDIO_SINK@")
        printf '%s\n' "\$3" > "${HK_STATE}/vol"
        ;;
    "set-mute @DEFAULT_AUDIO_SINK@")
        printf '%s\n' "\$3" > "${HK_STATE}/mute"
        ;;
esac
exit 0
EOF
cat > "${HK_BIN}/pactl" <<EOF
#!/usr/bin/env bash
echo "pactl \$*" >> "${HK_LOG}"
exit 0
EOF
cat > "${HK_BIN}/pw-play" <<EOF
#!/usr/bin/env bash
echo "pw-play \$*" >> "${HK_PLAY_LOG}"
exit 0
EOF
cat > "${HK_BIN}/paplay" <<EOF
#!/usr/bin/bash
echo "paplay \$*" >> "${HK_PLAY_LOG}"
exit 0
EOF
chmod +x "${HK_BIN}/wpctl" "${HK_BIN}/pactl" "${HK_BIN}/pw-play" "${HK_BIN}/paplay"

# Mute from 0.50 unmuted -> saves 0.50, sets vol=0.0, mute=1
PATH="${HK_BIN}:${PATH}" OPD_GAMEMODE_STATE_DIR="${HK_STATE}" OPD_VOLUME_SOUND="${HK_SOUND}" \
    python3 "${GAMEMODE_HOTKEYS}" --test-action mute
test "$(cat "${HK_STATE}/mute")" = "1"
grep -q '^0\.0000$' "${HK_STATE}/vol"
grep -q '^0\.5000$' "${HK_STATE}/mute-volume"

# Unmute from 0.00 muted -> mute=0, restores 0.50, plays chime via pw-play
: > "${HK_PLAY_LOG}"
PATH="${HK_BIN}:${PATH}" OPD_GAMEMODE_STATE_DIR="${HK_STATE}" OPD_VOLUME_SOUND="${HK_SOUND}" \
    python3 "${GAMEMODE_HOTKEYS}" --test-action mute
test "$(cat "${HK_STATE}/mute")" = "0"
grep -q '^0\.5000$' "${HK_STATE}/vol"
test ! -e "${HK_STATE}/mute-volume"
grep -qx "pw-play --media-role=Game --latency=20ms --volume=1.0 ${HK_SOUND}" "${HK_PLAY_LOG}"
! grep -q -- '--media-role=Notification' "${HK_PLAY_LOG}"

# Real PCM WAV gets 60 ms leading silence wake-up pad; OPD_VOLUME_WAKE_PAD_MS=0 bypasses it
HK_REAL_WAV="${HK_TMP}/real_chime.wav"
python3 - "${HK_REAL_WAV}" <<'PYEOF'
import struct, sys, wave
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(44100)
    frames = b"".join(struct.pack("<hh", 12000, -12000) if i % 2 == 0 else struct.pack("<hh", -12000, 12000) for i in range(441))
    w.writeframes(frames)
PYEOF

: > "${HK_PLAY_LOG}"
PATH="${HK_BIN}:${PATH}" OPD_GAMEMODE_STATE_DIR="${HK_STATE}" OPD_VOLUME_SOUND="${HK_REAL_WAV}" \
    python3 "${GAMEMODE_HOTKEYS}" --test-action volume_chime
HK_PAD_WAV="${HK_STATE}/volume-chime-pad60.wav"
grep -qx "pw-play --media-role=Game --latency=20ms --volume=1.0 ${HK_PAD_WAV}" "${HK_PLAY_LOG}"
python3 - "${HK_REAL_WAV}" "${HK_PAD_WAV}" <<'PYEOF'
import sys, wave
with wave.open(sys.argv[1], "rb") as orig, wave.open(sys.argv[2], "rb") as pad:
    assert pad.getnchannels() == 2
    assert pad.getsampwidth() == 2
    assert pad.getframerate() == 44100
    expected_pad = round(44100 * 60 / 1000.0)
    orig_frames = orig.readframes(orig.getnframes())
    assert pad.getnframes() == expected_pad + orig.getnframes()
    pad_bytes = pad.readframes(expected_pad)
    tail_bytes = pad.readframes(orig.getnframes())
    assert pad_bytes == b"\x00" * (expected_pad * 4)
    assert tail_bytes == orig_frames
PYEOF

: > "${HK_PLAY_LOG}"
PATH="${HK_BIN}:${PATH}" OPD_GAMEMODE_STATE_DIR="${HK_STATE}" OPD_VOLUME_SOUND="${HK_REAL_WAV}" OPD_VOLUME_WAKE_PAD_MS=0 \
    python3 "${GAMEMODE_HOTKEYS}" --test-action volume_chime
grep -qx "pw-play --media-role=Game --latency=20ms --volume=1.0 ${HK_REAL_WAV}" "${HK_PLAY_LOG}"

# VolumeFeedbackMonitor triggers Game-role chime under LANGUAGE=zh_CN
printf '0.50\n' > "${HK_STATE}/vol"
printf '0\n' > "${HK_STATE}/mute"
cat > "${HK_BIN}/pactl" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == "subscribe" ]]; then
    echo "pactl-env LC_ALL=\${LC_ALL:-} LANG=\${LANG:-} LANGUAGE=\${LANGUAGE:-}" >> "${HK_LOG}"
    printf '0.55\n' > "${HK_STATE}/vol"
    echo "Event 'change' on sink #733"
    sleep 0.4
    exit 0
fi
echo "pactl \$*" >> "${HK_LOG}"
exit 0
EOF
chmod +x "${HK_BIN}/pactl"
: > "${HK_LOG}"
: > "${HK_PLAY_LOG}"
LANGUAGE=zh_CN LANG=en_DK.UTF-8 PATH="${HK_BIN}:${PATH}" OPD_GAMEMODE_STATE_DIR="${HK_STATE}" OPD_VOLUME_SOUND="${HK_SOUND}" \
    python3 - "${GAMEMODE_HOTKEYS}" <<'PYEOF'
import importlib.machinery, importlib.util, sys, time
loader = importlib.machinery.SourceFileLoader("opd_hk", sys.argv[1])
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
mon = mod.VolumeFeedbackMonitor()
mon.start()
time.sleep(0.3)
mod.RUNNING = False
mon.stop()
mod._wait_chimes_for_test()
PYEOF
grep -q 'pactl-env LC_ALL=C LANG=C LANGUAGE=C' "${HK_LOG}"
grep -qx "pw-play --media-role=Game --latency=20ms --volume=1.0 ${HK_SOUND}" "${HK_PLAY_LOG}"

# Restore simple fake pactl for fallback test
cat > "${HK_BIN}/pactl" <<EOF
#!/usr/bin/env bash
echo "pactl \$*" >> "${HK_LOG}"
exit 0
EOF
chmod +x "${HK_BIN}/pactl"

# Explicit volume_chime falls back to paplay if pw-play is missing
rm -f "${HK_BIN}/pw-play"
: > "${HK_PLAY_LOG}"
PATH="${HK_BIN}" OPD_VOLUME_SOUND="${HK_SOUND}" \
    /usr/bin/python3 "${GAMEMODE_HOTKEYS}" --test-action volume_chime
grep -qx "paplay --latency-msec=20 --stream-name=opd-volume-chime ${HK_SOUND}" "${HK_PLAY_LOG}"

: > "${HK_LOG}"
PATH="${HK_BIN}:${PATH}" python3 "${GAMEMODE_HOTKEYS}" --test-action micmute
grep -qx 'wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle' "${HK_LOG}"

# wpctl fails -> mute falls back cleanly to pactl
cat > "${HK_BIN}/wpctl" <<EOF
#!/usr/bin/env bash
exit 1
EOF
chmod +x "${HK_BIN}/wpctl"
: > "${HK_LOG}"
PATH="${HK_BIN}:${PATH}" OPD_GAMEMODE_STATE_DIR="${HK_STATE}" python3 "${GAMEMODE_HOTKEYS}" --test-action mute
grep -qx 'pactl set-sink-mute @DEFAULT_SINK@ toggle' "${HK_LOG}"

printf '2047\n' > "${HK_BL}/max_brightness"
printf '200\n' > "${HK_BL}/brightness"
OPD_BACKLIGHT_DIR="${HK_BL}" python3 "${GAMEMODE_HOTKEYS}" --test-action brightness_down
test "$(cat "${HK_BL}/brightness")" = "98"

printf '50\n' > "${HK_BL}/brightness"
OPD_BACKLIGHT_DIR="${HK_BL}" python3 "${GAMEMODE_HOTKEYS}" --test-action brightness_down
test "$(cat "${HK_BL}/brightness")" = "41"

printf '2000\n' > "${HK_BL}/brightness"
OPD_BACKLIGHT_DIR="${HK_BL}" python3 "${GAMEMODE_HOTKEYS}" --test-action brightness_up
test "$(cat "${HK_BL}/brightness")" = "2047"

# Live read-only smoke test on real /sys
python3 "${OPD_POWER}" status >/dev/null

# 10. opd-power: power-saver alias, gpu-cap, status --json fields, pkexec guard
python3 "${OPD_POWER}" --sysfs-root "${TMP}" profile power-saver >/dev/null
test "$(cat "${TMP}/sys/devices/system/cpu/cpufreq/policy6/scaling_max_freq")" = "2841600"
test "$(cat "${TMP}/sys/class/devfreq/3d00000.gpu/max_freq")" = "832000000"
test "$(cat "${TMP}/sys/class/devfreq/1d84000.ufs/governor")" = "simple_ondemand"
test "$(cat "${TMP}/sys/bus/platform/devices/1d84000.ufs/clkscale_enable")" = "1"
python3 - "${OPD_POWER}" "${TMP}" <<'PYEOF'
import json, subprocess, sys
opd_power, mock = sys.argv[1], sys.argv[2]

def status_json():
    out = subprocess.check_output([sys.executable, opd_power, "--sysfs-root", mock, "status", "--json"], text=True)
    return json.loads(out)

def set_profile(name):
    subprocess.check_call([sys.executable, opd_power, "--sysfs-root", mock, "profile", name], stdout=subprocess.DEVNULL)

def set_gpu_cap(val):
    subprocess.check_call([sys.executable, opd_power, "--sysfs-root", mock, "gpu-cap", val], stdout=subprocess.DEVNULL)

def set_active_tuned(val):
    with open(f"{mock}/etc/tuned/active_profile", "w", encoding="utf-8") as f:
        f.write(val + "\n")

# Check effective_profile across the 3 canonical profiles (+ legacy aliases)
set_active_tuned("powersave")
set_profile("power-saver")
d = status_json()
assert d["effective_profile"] == "power-saver", d
assert d["gpu_cap_mhz"] == 832, d
assert d["bypass_active"] is False, d

set_active_tuned("balanced")
set_profile("balanced")
d = status_json()
assert d["effective_profile"] == "balanced", d
assert d["gpu_cap_mhz"] is None, d

set_profile("gaming")
assert status_json()["effective_profile"] == "balanced"

# gpu-cap preserves min_freq while lowering max_freq
set_gpu_cap("832")
assert open(f"{mock}/sys/class/devfreq/3d00000.gpu/min_freq").read().strip() == "443000000"
assert open(f"{mock}/sys/class/devfreq/3d00000.gpu/max_freq").read().strip() == "832000000"

# gpu-cap auto restores max_freq without clearing min_freq
set_gpu_cap("auto")
assert open(f"{mock}/sys/class/devfreq/3d00000.gpu/min_freq").read().strip() == "443000000"
assert open(f"{mock}/sys/class/devfreq/3d00000.gpu/max_freq").read().strip() == "1100000000"
d = status_json()
assert d["effective_profile"] == "balanced", d
assert d["gpu_cap_mhz"] is None, d

set_active_tuned("throughput-performance")
set_profile("performance")
d = status_json()
assert d["effective_profile"] == "performance", d

# gpu-cap clamps higher min_freq down to cap when needed
set_profile("extreme")
assert status_json()["effective_profile"] == "performance"
set_gpu_cap("443")
assert open(f"{mock}/sys/class/devfreq/3d00000.gpu/min_freq").read().strip() == "443000000"
assert open(f"{mock}/sys/class/devfreq/3d00000.gpu/max_freq").read().strip() == "443000000"

# Restore balanced + verify bypass_active
set_active_tuned("balanced")
set_profile("balanced")
with open(f"{mock}/sys/class/power_supply/qcom-battmgr-bat/charge_control_start_threshold", "w") as f:
    f.write("79\n")
with open(f"{mock}/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold", "w") as f:
    f.write("80\n")
assert status_json()["bypass_active"] is True
PYEOF

# PKEXEC_UID forbids --sysfs-root override
rc=0
PKEXEC_UID=1000 python3 "${OPD_POWER}" --sysfs-root "${TMP}" status >/dev/null 2>&1 || rc=$?
test "${rc}" -eq 1

# 11. opd-power Polkit policy & rule
python3 -c 'import xml.etree.ElementTree as ET; ET.parse("'"${ROOT}/packaging/opd2413-gaming/src/polkit/org.opd2413.power.policy"'")'
grep -q 'org.opd2413.power.control' "${ROOT}/packaging/opd2413-gaming/src/polkit/org.opd2413.power.policy"
grep -q '/usr/bin/opd-power' "${ROOT}/packaging/opd2413-gaming/src/polkit/org.opd2413.power.policy"
grep -q 'org.opd2413.power.control' "${ROOT}/packaging/opd2413-gaming/src/polkit/60-opd2413-power.rules"
grep -q 'subject.isInGroup("wheel")' "${ROOT}/packaging/opd2413-gaming/src/polkit/60-opd2413-power.rules"

# 12. opd-game: --fps fallback inside Game Mode + gaming.conf DEFAULT_FPS_LIMIT
GM_CONF="${TMP}/gaming.conf"
printf 'DEFAULT_FPS_LIMIT=40\n' > "${GM_CONF}"

out="$(OPD_GAMING_CONF="${GM_CONF}" env -u GAMESCOPE_WAYLAND_DISPLAY -u OPD_GAMEMODE_SESSION -u VKD3D_FRAME_RATE -u DXVK_FRAME_RATE OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run -- echo hi)"
grep -q '^VKD3D_FRAME_RATE=40$' <<<"$out"
grep -q '^DXVK_FRAME_RATE=40$' <<<"$out"

out="$(OPD_GAMING_CONF="${GM_CONF}" env -u GAMESCOPE_WAYLAND_DISPLAY -u OPD_GAMEMODE_SESSION -u VKD3D_FRAME_RATE -u DXVK_FRAME_RATE OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" "${OPD_GAME}" --dry-run --fps-limit 60 -- echo hi)"
grep -q '^VKD3D_FRAME_RATE=60$' <<<"$out"
grep -q '^DXVK_FRAME_RATE=60$' <<<"$out"

out="$(OPD_GAMING_CONF=/dev/null env -u GAMESCOPE_WAYLAND_DISPLAY -u VKD3D_FRAME_RATE -u DXVK_FRAME_RATE OPD_POWER_PROFILE_OVERRIDE=balanced OPD_TURNIP_DIR="${FAKE_TURNIP}" OPD_GAMEMODE_SESSION=1 "${OPD_GAME}" --dry-run --gamescope --fps 40 -- echo hi)"
grep -q '^IN_OUTER_GAMESCOPE=1$' <<<"$out"
grep -q '^VKD3D_FRAME_RATE=40$' <<<"$out"
grep -q '^DXVK_FRAME_RATE=40$' <<<"$out"

# 13. opd-gamemode-restore-power (success removes state, failure keeps state)
RP_STATE="${TMP}/rp_state"
RP_LOG="${TMP}/rp.log"
mkdir -p "${RP_STATE}"
cat > "${TMP}/fake_power_ok" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${RP_LOG}"
exit 0
EOF
cat > "${TMP}/fake_power_fail" <<EOF
#!/usr/bin/env bash
echo "fail \$*" >> "${RP_LOG}"
exit 1
EOF
chmod +x "${TMP}/fake_power_ok" "${TMP}/fake_power_fail"

printf 'PREV_PROFILE=balanced\nPREV_GPU_CAP=832\n' > "${RP_STATE}/prev-power.state"
: > "${RP_LOG}"
OPD_GAMEMODE_STATE_DIR="${RP_STATE}" OPD_POWER_BIN="${TMP}/fake_power_ok" OPD_PKEXEC_BIN="" "${GAMEMODE_RESTORE_POWER}"
test ! -e "${RP_STATE}/prev-power.state"
grep -qx 'profile balanced' "${RP_LOG}"
grep -qx 'gpu-cap 832' "${RP_LOG}"

printf 'PREV_PROFILE=performance\nPREV_GPU_CAP=auto\n' > "${RP_STATE}/prev-power.state"
: > "${RP_LOG}"
OPD_GAMEMODE_STATE_DIR="${RP_STATE}" OPD_POWER_BIN="${TMP}/fake_power_fail" OPD_PKEXEC_BIN="" "${GAMEMODE_RESTORE_POWER}"
test -f "${RP_STATE}/prev-power.state"
grep -qx 'fail profile performance' "${RP_LOG}"

# 14. Desktop files use system gamepad icon (no misleading Icon=steam)
grep -qx 'Icon=input-gamepad' "${ROOT}/packaging/opd2413-gaming/src/applications/opd-gaming.desktop"
grep -qx 'Icon=input-gamepad' "${ROOT}/packaging/opd2413-gaming/src/applications/opd2413-return-to-gamemode.desktop"
! grep -q '^Icon=steam$' "${ROOT}/packaging/opd2413-gaming/src/applications/opd2413-return-to-gamemode.desktop"

# 15. Headless Qt6 (PySide6) GUI smoke test for opd-gaming
GUI_CONF="${TMP}/gui-gaming.conf"
QT_QPA_PLATFORM=offscreen python3 - "${OPD_GAMING}" "${OPD_POWER}" "${TMP}" "${GUI_CONF}" <<'PYEOF'
import importlib.machinery, importlib.util, pathlib, sys
from PySide6 import QtCore, QtWidgets

gui_path, power_path, mock_root, conf_path = sys.argv[1], sys.argv[2], sys.argv[3], pathlib.Path(sys.argv[4])
loader = importlib.machinery.SourceFileLoader("opd_gaming_mod", gui_path)
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

app = QtWidgets.QApplication([])
win = mod.OpdGamingWindow(
    sysfs_root=mock_root,
    config_path=conf_path,
    opd_power_path=power_path,
    enable_dbus=False,
)
win.show()
app.processEvents()

# Exact 3 unified profiles across top buttons and Game Mode dropdown
expected_keys = ["power-saver", "balanced", "performance"]
expected_labels = ["省电", "均衡", "性能"]
assert list(win.profile_buttons.keys()) == expected_keys, list(win.profile_buttons.keys())
assert [win.gm_profile_combo.itemData(i) for i in range(win.gm_profile_combo.count())] == expected_keys
assert [win.gm_profile_combo.itemText(i) for i in range(win.gm_profile_combo.count())] == expected_labels

# Flat layout: no QGroupBox, no gpu_cap_buttons, no main-window HLine divider
assert len(win.findChildren(QtWidgets.QGroupBox)) == 0, "expected no QGroupBox"
assert not hasattr(win, "gpu_cap_buttons"), "expected gpu_cap_buttons removed"
popover_menus = (win.profile_help_menu, win.bypass_help_menu)
main_hlines = [
    f for f in win.findChildren(QtWidgets.QFrame)
    if f.frameShape() == QtWidgets.QFrame.Shape.HLine
    and not any(m.isAncestorOf(f) for m in popover_menus)
]
assert len(main_hlines) == 0, f"unexpected main-window HLine frames: {main_hlines}"

# Vertical order: profile -> Game Mode auto-profile -> bypass -> FPS -> Game Mode CTA
y_of = lambda w: w.mapTo(win, QtCore.QPoint(0, 0)).y()
assert y_of(win.profile_buttons["balanced"]) < y_of(win.gm_profile_combo)
assert y_of(win.gm_profile_combo) < y_of(win.bypass_check)
assert y_of(win.bypass_check) < y_of(win.fps_buttons["0"])
assert y_of(win.fps_buttons["0"]) < y_of(win.gamemode_btn)

# Game Mode CTA button is large, highlighted, icon-free, and horizontally centered
assert win.gamemode_btn.icon().isNull(), "expected no icon on gamemode_btn"
assert "background-color:" in win.gamemode_btn.styleSheet()
assert win.gamemode_btn.height() >= 40, win.gamemode_btn.height()
assert win.gamemode_btn.width() >= 220, win.gamemode_btn.width()
cta_center = win.gamemode_btn.mapTo(win, QtCore.QPoint(0, 0)).x() + win.gamemode_btn.width() / 2.0
assert abs(cta_center - win.width() / 2.0) <= 2.0, (cta_center, win.width())

# Profile help rows contain no parenthetical annotations
for heading, desc in mod.PROFILE_HELP_ROWS:
    for ch in ("（", "）", "(", ")"):
        assert ch not in heading and ch not in desc, (heading, desc)

# Initial profile matches mock sysfs (balanced)
assert win.profile_buttons["balanced"].isChecked(), "expected balanced selected"

# "?" help popovers for power profiles and bypass charging render without clipping
assert win.help_btn.text() == "?"
assert win.bypass_help_btn.text() == "?"
for btn, menu in (
    (win.help_btn, win.profile_help_menu),
    (win.bypass_help_btn, win.bypass_help_menu),
):
    win._show_popover(btn, menu)
    app.processEvents()
    hint = menu.sizeHint()
    assert hint.width() >= 340, f"popover too narrow: {hint}"
    assert hint.height() >= 100, f"popover too short: {hint}"
    for lbl in menu._labels:
        assert lbl.width() >= 300, f"label too narrow: {lbl.width()}"
        need_h = lbl.heightForWidth(lbl.width())
        assert lbl.height() >= need_h, f"label clipped: {lbl.height()} < {need_h} ({lbl.text()!r})"
    menu.close()
    app.processEvents()

# Changing FPS limit writes DEFAULT_FPS_LIMIT=40 to temp config
win.fps_buttons["40"].click()
app.processEvents()
conf = mod.read_gaming_conf(conf_path)
assert conf.get("DEFAULT_FPS_LIMIT") == "40", conf

# Default universal Game Mode auto-profile is enabled and points to "balanced"
assert win.gm_auto_check.isChecked(), "expected GAMEMODE_AUTO_PROFILE default checked"
assert win.gm_profile_combo.currentData() == "balanced", win.gm_profile_combo.currentData()

# Toggling Game Mode auto-profile off then back on persists expected defaults
win.gm_auto_check.setChecked(False)
app.processEvents()
conf = mod.read_gaming_conf(conf_path)
assert conf.get("GAMEMODE_AUTO_PROFILE") == "0", conf
win.gm_auto_check.setChecked(True)
app.processEvents()
conf = mod.read_gaming_conf(conf_path)
assert conf.get("GAMEMODE_AUTO_PROFILE") == "1", conf
assert conf.get("GAMEMODE_PROFILE") == "balanced", conf
assert conf.get("GAMEMODE_RESTORE_PROFILE") == "1", conf
win.close()

# Legacy gaming.conf profile names normalize cleanly on load
for raw_name, expected in (("gaming", "balanced"), ("extreme", "performance"), ("silent", "power-saver")):
    legacy_conf = conf_path.with_name(f"legacy-{raw_name}.conf")
    legacy_conf.write_text(f"GAMEMODE_AUTO_PROFILE=1\nGAMEMODE_PROFILE={raw_name}\n", encoding="utf-8")
    w2 = mod.OpdGamingWindow(
        sysfs_root=mock_root,
        config_path=legacy_conf,
        opd_power_path=power_path,
        enable_dbus=False,
    )
    assert w2.gm_profile_combo.currentData() == expected, (raw_name, w2.gm_profile_combo.currentData())
    w2.close()
PYEOF

echo "PASS: opd2413-gaming offline tests"
