#!/usr/bin/env bash
# Build patched libliftoff (multi-primary stacking fix from armadaos-freedom)
# and gamescope 3.16.31 (force-vulkan-realtime, ARM64 virtual white, redundant
# Steam placeholder skip, SDR FSR->SGSR resolution, plus OPD2413 DPU12 UBWC
# direct-scanout guard) inside a clean Fedora 45 aarch64 podman container and
# install side-by-side into user-space (~/.local/bin + ~/.local/lib/opd2413-gamescope)
# without touching Fedora system RPMs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
ARMADA_PATCHES="${1:-${ROOT}/../armadaos-freedom/packages/gamescope/patches}"
OUT_DIR="${ROOT}/out/gamescope-opd2413"
SRPM_DIR="${OUT_DIR}/srpms"
IMG_BASE="localhost/opd2413-builder-gamescope:fc45"
IMG_DEPS="localhost/opd2413-builder-gamescope:fc45-deps"
JOBS="$(nproc --ignore=1)"
MARCH_FLAGS="-O2 -march=armv8.2-a+fp16+dotprod+i8mm -mtune=cortex-a78"

for p in \
    0009-main-add-opt-in-force-vulkan-realtime.patch \
    0018-steamcompmgr-arm64-virtual-white.patch \
    0020-libliftoff-fix-multiple-primary-plane-stacking.patch \
    0026-upscale-use-sgsr-for-sdr-fsr-requests.patch \
    0042-steamcompmgr-skip-redundant-steam-placeholder.patch; do
    if [[ ! -f "${ARMADA_PATCHES}/${p}" ]]; then
        echo "build-gamescope-opd2413: missing patch ${ARMADA_PATCHES}/${p}" >&2
        exit 1
    fi
done

mkdir -p "${SRPM_DIR}"

if ! podman image exists "${IMG_BASE}"; then
    echo "==> Building base Fedora 45 builder image (${IMG_BASE})..."
    TMP_DF="$(mktemp -d)"
    trap 'rm -rf "${TMP_DF}"' EXIT
    cat > "${TMP_DF}/Containerfile" <<'EOF'
FROM registry.fedoraproject.org/fedora:45
RUN dnf --disablerepo='*' --enablerepo=fedora --enablerepo=updates install -y \
        dnf5-plugins rpm-build rpmdevtools gcc gcc-c++ meson ninja-build \
        pkgconf-pkg-config git patch python3 cpio \
    && dnf clean all
EOF
    podman build -t "${IMG_BASE}" "${TMP_DF}"
    rm -rf "${TMP_DF}"
    trap - EXIT
fi

if ! ls "${SRPM_DIR}"/libliftoff-0.5.0-*.src.rpm >/dev/null 2>&1 || \
   ! ls "${SRPM_DIR}"/gamescope-3.16.31-*.src.rpm >/dev/null 2>&1; then
    echo "==> Downloading Fedora 45 SRPMs for libliftoff and gamescope..."
    podman run --rm --security-opt label=disable \
        -v "${OUT_DIR}:/work:rw" \
        "${IMG_BASE}" \
        bash -c "set -euo pipefail
            dnf --disablerepo='*' --enablerepo=fedora --enablerepo=updates \
                --enablerepo=fedora-source --enablerepo=updates-source \
                download --source --destdir=/work/srpms \
                libliftoff-0.5.0-6.fc45 gamescope-3.16.31-1.fc45"
fi

if ! podman image exists "${IMG_DEPS}"; then
    echo "==> Caching SRPM build dependencies into ${IMG_DEPS}..."
    TMP_C="opd2413-gs-deps-$$"
    podman rm -f "${TMP_C}" >/dev/null 2>&1 || true
    podman run --name "${TMP_C}" --security-opt label=disable \
        -v "${SRPM_DIR}:/srpms:ro" \
        "${IMG_BASE}" \
        bash -c "set -euo pipefail
            dnf --disablerepo='*' --enablerepo=fedora --enablerepo=updates builddep -y \
                /srpms/libliftoff-0.5.0-*.src.rpm /srpms/gamescope-3.16.31-*.src.rpm
            dnf clean all"
    podman commit "${TMP_C}" "${IMG_DEPS}"
    podman rm -f "${TMP_C}" >/dev/null
fi

echo "==> Building patched libliftoff + gamescope 3.16.31 with -j${JOBS}..."
podman run --rm -i --security-opt label=disable \
    -v "${OUT_DIR}:/work:rw" \
    -v "${ARMADA_PATCHES}:/armada-patches:ro" \
    -e "JOBS=${JOBS}" \
    -e "MARCH_FLAGS=${MARCH_FLAGS}" \
    "${IMG_DEPS}" \
    bash -s <<'CONTEOF'
set -euo pipefail

rm -rf /work/rpm /work/src-liftoff /work/build-liftoff /work/liftoff-prefix \
       /work/src-gamescope /work/build-gamescope /work/stage-gamescope
mkdir -p /work/rpm/{SPECS,SOURCES,BUILD,BUILDROOT,RPMS,SRPMS} \
         /work/src-liftoff /work/liftoff-prefix /work/stage-gamescope

rpm -i --define "_topdir /work/rpm" \
    /work/srpms/libliftoff-0.5.0-*.src.rpm \
    /work/srpms/gamescope-3.16.31-*.src.rpm

echo "--- [A] Unpacking & patching libliftoff ---"
tar -xzf /work/rpm/SOURCES/libliftoff-v0.5.0.tar.gz -C /work/src-liftoff --strip-components=1
patch -d /work/src-liftoff -p3 --fuzz=0 < /armada-patches/0020-libliftoff-fix-multiple-primary-plane-stacking.patch

echo "--- [A] Building & testing libliftoff ---"
CFLAGS="${MARCH_FLAGS}" meson setup /work/build-liftoff /work/src-liftoff \
    --prefix=/usr --libdir=lib64 --buildtype=release
ninja -C /work/build-liftoff -j"${JOBS}"
meson test -C /work/build-liftoff --print-errorlogs
DESTDIR=/work/liftoff-prefix ninja -C /work/build-liftoff install

echo "--- [B] Unpacking gamescope 3.16.31 with Fedora patches ---"
rpmbuild -bp --nodeps --define "_topdir /work/rpm" /work/rpm/SPECS/gamescope.spec
GS_SRC="$(find /work/rpm/BUILD -maxdepth 3 -type f -name meson.build -path '*/gamescope-3.16.31*' | head -n1 | xargs dirname)"
cp -a "${GS_SRC}" /work/src-gamescope
echo "  gamescope source: /work/src-gamescope (from ${GS_SRC})"

echo "--- [B] Applying armadaos-freedom patches (0018, 0042, 0026) ---"
patch -d /work/src-gamescope -p1 < /armada-patches/0018-steamcompmgr-arm64-virtual-white.patch
patch -d /work/src-gamescope -p1 < /armada-patches/0026-upscale-use-sgsr-for-sdr-fsr-requests.patch
# Apply only the src/steamcompmgr.cpp hunks from 0042 (skip test script file).
python3 - <<'PY0042'
from pathlib import Path
import subprocess

patch_path = Path("/armada-patches/0042-steamcompmgr-skip-redundant-steam-placeholder.patch")
text = patch_path.read_text(encoding="utf-8")
parts = text.split("diff --git ")
code_hunk = text.split("--- /dev/null")[0]
subprocess.run(["patch", "-d", "/work/src-gamescope", "-p1"], input=code_hunk, text=True, check=True)
PY0042

echo "--- [B] Applying 0009 (force-vulkan-realtime) & OPD2413 UBWC scanout guard ---"
python3 - <<'PYPATCH'
from pathlib import Path

root = Path("/work/src-gamescope")


def patch_exact(rel_path: str, old: str, new: str, label: str) -> None:
    p = root / rel_path
    text = p.read_text(encoding="utf-8")
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"patch {label} ({rel_path}): expected 1 match, got {count}")
    p.write_text(text.replace(old, new, 1), encoding="utf-8")


# 1. Port armadaos-freedom 0009-main-add-opt-in-force-vulkan-realtime.patch to 3.16.31
patch_exact(
    "src/main.cpp",
    "bool g_bAllowDeferredBackend = false;\n",
    "bool g_bAllowDeferredBackend = false;\nbool g_bForceVulkanRealtime = false;\n",
    "0009-main-global",
)
patch_exact(
    "src/main.cpp",
    '\t{ "allow-deferred-backend", no_argument, nullptr, 0 },\n',
    '\t{ "allow-deferred-backend", no_argument, nullptr, 0 },\n'
    '\t{ "force-vulkan-realtime", no_argument, nullptr, 0 },\n',
    "0009-main-opt",
)
patch_exact(
    "src/main.cpp",
    '\t"  --allow-deferred-backend       Allows initting the backend in a deferred way, if it doesn\'t work immediately. (Note: This has some very minor correctness compromises that you should consider wrt. your platform with modifiers, etc).\\n"\n',
    '\t"  --allow-deferred-backend       Allows initting the backend in a deferred way, if it doesn\'t work immediately. (Note: This has some very minor correctness compromises that you should consider wrt. your platform with modifiers, etc).\\n"\n'
    '\t"  --force-vulkan-realtime        Request realtime-priority Vulkan queues without CAP_SYS_NICE.\\n"\n',
    "0009-main-usage",
)
patch_exact(
    "src/main.cpp",
    '\t\t\t\t} else if (strcmp(opt_name, "allow-deferred-backend") == 0) {\n'
    '\t\t\t\t\tg_bAllowDeferredBackend = true;\n',
    '\t\t\t\t} else if (strcmp(opt_name, "allow-deferred-backend") == 0) {\n'
    '\t\t\t\t\tg_bAllowDeferredBackend = true;\n'
    '\t\t\t\t} else if (strcmp(opt_name, "force-vulkan-realtime") == 0) {\n'
    '\t\t\t\t\tg_bForceVulkanRealtime = true;\n',
    "0009-main-parse",
)
patch_exact(
    "src/rendervulkan.cpp",
    "extern bool g_bAllowDeferredBackend;\n",
    "extern bool g_bAllowDeferredBackend;\nextern bool g_bForceVulkanRealtime;\n",
    "0009-vk-extern",
)
patch_exact(
    "src/rendervulkan.cpp",
    "\tfloat queuePriorities = 1.0f;\n\n"
    "\tVkDeviceQueueGlobalPriorityCreateInfoEXT queueCreateInfoEXT = {",
    "\tfloat queuePriorities = 1.0f;\n"
    '\tconst bool useRealtimeVulkanQueue = gamescope::Process::HasCapSysNice() || g_bForceVulkanRealtime || env_to_bool( getenv( "GAMESCOPE_FORCE_VULKAN_REALTIME" ) );\n'
    "\tif ( useRealtimeVulkanQueue )\n"
    '\t\tvk_log.infof( "requesting realtime-priority Vulkan queues" );\n\n'
    "\tVkDeviceQueueGlobalPriorityCreateInfoEXT queueCreateInfoEXT = {",
    "0009-vk-flag",
)
patch_exact(
    "src/rendervulkan.cpp",
    "\t\t\t.pNext = gamescope::Process::HasCapSysNice() ? &queueCreateInfoEXT : nullptr,\n"
    "\t\t\t.queueFamilyIndex = m_queueFamily,",
    "\t\t\t.pNext = useRealtimeVulkanQueue ? &queueCreateInfoEXT : nullptr,\n"
    "\t\t\t.queueFamilyIndex = m_queueFamily,",
    "0009-vk-q0",
)
patch_exact(
    "src/rendervulkan.cpp",
    "\t\t\t.pNext = gamescope::Process::HasCapSysNice() ? &queueCreateInfoEXT : nullptr,\n"
    "\t\t\t.queueFamilyIndex = m_generalQueueFamily,",
    "\t\t\t.pNext = useRealtimeVulkanQueue ? &queueCreateInfoEXT : nullptr,\n"
    "\t\t\t.queueFamilyIndex = m_generalQueueFamily,",
    "0009-vk-q1",
)
patch_exact(
    "src/rendervulkan.cpp",
    "\tif ( res == VK_ERROR_NOT_PERMITTED_KHR && gamescope::Process::HasCapSysNice() )\n"
    "\t{\n"
    '\t\tfprintf(stderr, "vkCreateDevice failed with a high-priority queue (general + compute). Falling back to regular priority (general).\\n");\n'
    "\t\tqueueCreateInfos[1].pNext = nullptr;\n"
    "\t\tres = vk.CreateDevice(physDev(), &deviceCreateInfo, nullptr, &m_device);\n"
    "\n\n"
    "\t\tif ( res == VK_ERROR_NOT_PERMITTED_KHR && gamescope::Process::HasCapSysNice() )",
    "\tif ( res == VK_ERROR_NOT_PERMITTED_KHR && useRealtimeVulkanQueue )\n"
    "\t{\n"
    '\t\tfprintf(stderr, "vkCreateDevice failed with a high-priority queue (general + compute). Falling back to regular priority (general).\\n");\n'
    "\t\tqueueCreateInfos[1].pNext = nullptr;\n"
    "\t\tres = vk.CreateDevice(physDev(), &deviceCreateInfo, nullptr, &m_device);\n"
    "\n\n"
    "\t\tif ( res == VK_ERROR_NOT_PERMITTED_KHR && useRealtimeVulkanQueue )",
    "0009-vk-fallback",
)

# 2. OPD2413 DPU12 UBWC direct-scanout safety guard (GAMESCOPE_DISABLE_UBWC_SCANOUT)
patch_exact(
    "src/Backends/DRMBackend.cpp",
    "static bool get_plane_formats( struct drm_t *drm, gamescope::CDRMPlane *pPlane, struct wlr_drm_format_set *pFormatSet )",
    "#ifndef DRM_FORMAT_MOD_QCOM_COMPRESSED\n"
    "#define DRM_FORMAT_MOD_QCOM_COMPRESSED fourcc_mod_code(QCOM, 1)\n"
    "#endif\n\n"
    "extern bool env_to_bool(const char *env);\n\n"
    "static bool is_ubwc_scanout_disabled()\n"
    "{\n"
    '\tstatic bool disabled = env_to_bool( getenv( "GAMESCOPE_DISABLE_UBWC_SCANOUT" ) );\n'
    "\treturn disabled;\n"
    "}\n\n"
    "static bool get_plane_formats( struct drm_t *drm, gamescope::CDRMPlane *pPlane, struct wlr_drm_format_set *pFormatSet )",
    "ubwc-guard-helper",
)
patch_exact(
    "src/Backends/DRMBackend.cpp",
    "\t\t\tfor ( uint32_t j = 0; j < 64; j++ )\n"
    "\t\t\t{\n"
    "\t\t\t\tif ( pMods[i].formats & ( uint64_t(1) << j ) )\n"
    "\t\t\t\t\twlr_drm_format_set_add( pFormatSet, pFormats[j + pMods[i].offset], pMods[i].modifier );\n"
    "\t\t\t}",
    "\t\t\tif ( is_ubwc_scanout_disabled() && pMods[i].modifier == DRM_FORMAT_MOD_QCOM_COMPRESSED )\n"
    "\t\t\t\tcontinue;\n\n"
    "\t\t\tfor ( uint32_t j = 0; j < 64; j++ )\n"
    "\t\t\t{\n"
    "\t\t\t\tif ( pMods[i].formats & ( uint64_t(1) << j ) )\n"
    "\t\t\t\t\twlr_drm_format_set_add( pFormatSet, pFormats[j + pMods[i].offset], pMods[i].modifier );\n"
    "\t\t\t}",
    "ubwc-guard-formats",
)
patch_exact(
    "src/Backends/DRMBackend.cpp",
    "\tif (drmGetCap(drm->fd, DRM_CAP_ADDFB2_MODIFIERS, &cap) == 0 && cap != 0) {\n"
    "\t\tdrm->allow_modifiers = true;\n"
    "\t}\n",
    "\tif (drmGetCap(drm->fd, DRM_CAP_ADDFB2_MODIFIERS, &cap) == 0 && cap != 0) {\n"
    "\t\tdrm->allow_modifiers = true;\n"
    "\t}\n"
    "\tif ( is_ubwc_scanout_disabled() )\n"
    "\t{\n"
    '\t\tdrm_log.infof( "GAMESCOPE_DISABLE_UBWC_SCANOUT: filtering DRM_FORMAT_MOD_QCOM_COMPRESSED for linear DPU scanout" );\n'
    "\t}\n",
    "ubwc-guard-init",
)
patch_exact(
    "src/Backends/DRMBackend.cpp",
    "\tif ( !wlr_drm_format_set_has( &drm->formats, dma_buf->format, dma_buf->modifier ) )\n",
    "\tif ( is_ubwc_scanout_disabled() && dma_buf->modifier == DRM_FORMAT_MOD_QCOM_COMPRESSED )\n"
    "\t{\n"
    '\t\tdrm_log.debugf( "GAMESCOPE_DISABLE_UBWC_SCANOUT: rejecting UBWC DMA-BUF import so layer falls back to composition" );\n'
    "\t\treturn nullptr;\n"
    "\t}\n\n"
    "\tif ( !wlr_drm_format_set_has( &drm->formats, dma_buf->format, dma_buf->modifier ) )\n",
    "ubwc-guard-import",
)

print("  applied 0009 and OPD2413 UBWC direct-scanout guard successfully")
PYPATCH

echo "--- [B] Building gamescope 3.16.31 ---"
export PKG_CONFIG_PATH="/work/liftoff-prefix/usr/lib64/pkgconfig:/work/src-gamescope/pkgconfig:/usr/lib64/pkgconfig:/usr/share/pkgconfig"
export CFLAGS="${MARCH_FLAGS}"
export CXXFLAGS="${MARCH_FLAGS}"
# Escape $ORIGIN once for ninja/shell so readelf -d records literal $ORIGIN/../lib/opd2413-gamescope.
export LDFLAGS="-L/work/liftoff-prefix/usr/lib64 -Wl,-rpath,\$ORIGIN/../lib/opd2413-gamescope"

meson setup /work/build-gamescope /work/src-gamescope \
    --prefix=/usr \
    --libdir=lib64 \
    --buildtype=release \
    -Davif_screenshots=enabled \
    -Dbenchmark=disabled \
    -Ddrm_backend=enabled \
    -Denable_gamescope=true \
    -Denable_gamescope_wsi_layer=false \
    -Denable_openvr_support=false \
    -Dforce_fallback_for=[] \
    -Dinput_emulation=enabled \
    -Dpipewire=enabled \
    -Drt_cap=disabled \
    -Dsdl2_backend=enabled

ninja -C /work/build-gamescope -j"${JOBS}"
DESTDIR=/work/stage-gamescope meson install -C /work/build-gamescope --skip-subprojects

echo "--- [C] Verifying staged RUNPATH & libliftoff patch markers ---"
GS_DYNAMIC="$(readelf -d /work/stage-gamescope/usr/bin/gamescope)"
printf '%s\n' "${GS_DYNAMIC}" | grep -E 'RUNPATH|RPATH'
grep -q '\$ORIGIN/../lib/opd2413-gamescope' <<<"${GS_DYNAMIC}"
GS_STRINGS="$(strings /work/stage-gamescope/usr/bin/gamescope)"
grep -q 'GAMESCOPE_DISABLE_UBWC_SCANOUT' <<<"${GS_STRINGS}"
grep -q 'force-vulkan-realtime' <<<"${GS_STRINGS}"
LO_STRINGS="$(strings /work/liftoff-prefix/usr/lib64/libliftoff.so.0)"
grep -q 'plane zpos invalid' <<<"${LO_STRINGS}"
! grep -q 'layer zpos under primary' <<<"${LO_STRINGS}"
CONTEOF

echo "==> Installing patched gamescope and libliftoff into ~/.local ..."
LIB_DST="${HOME}/.local/lib/opd2413-gamescope"
BIN_DST="${HOME}/.local/bin"
rm -rf "${LIB_DST}"
mkdir -p "${LIB_DST}" "${BIN_DST}"

cp -a "${OUT_DIR}/liftoff-prefix/usr/lib64/libliftoff.so.0"* "${LIB_DST}/"
for b in gamescope gamescopectl gamescopereaper; do
    if [[ ! -x "${OUT_DIR}/stage-gamescope/usr/bin/${b}" ]]; then
        echo "build-gamescope-opd2413: missing staged binary ${b}" >&2
        exit 1
    fi
    install -m 0755 "${OUT_DIR}/stage-gamescope/usr/bin/${b}" "${BIN_DST}/${b}"
done

echo "==> Verifying host runtime resolution:"
HOST_DYNAMIC="$(readelf -d "${BIN_DST}/gamescope")"
printf '%s\n' "${HOST_DYNAMIC}" | grep -E 'RUNPATH|RPATH'
HOST_LDD="$(ldd "${BIN_DST}/gamescope")"
if grep -q "not found" <<<"${HOST_LDD}"; then
    echo "${HOST_LDD}" >&2
    echo "build-gamescope-opd2413: unresolved shared library!" >&2
    exit 1
fi
grep "libliftoff.so.0" <<<"${HOST_LDD}"
grep -q '/opd2413-gamescope/libliftoff.so.0' <<<"${HOST_LDD}" || {
    echo "build-gamescope-opd2413: gamescope did not resolve patched libliftoff.so.0!" >&2
    exit 1
}
HOST_GS_STRINGS="$(strings "${BIN_DST}/gamescope")"
grep -q 'GAMESCOPE_DISABLE_UBWC_SCANOUT' <<<"${HOST_GS_STRINGS}"
grep -q 'force-vulkan-realtime' <<<"${HOST_GS_STRINGS}"
HOST_LO_STRINGS="$(strings "${LIB_DST}/libliftoff.so.0")"
grep -q 'plane zpos invalid' <<<"${HOST_LO_STRINGS}"
! grep -q 'layer zpos under primary' <<<"${HOST_LO_STRINGS}"

echo "==> Running headless smoke test..."
CI=true GIT_TERMINAL_PROMPT=0 timeout -k 5s 15s \
    "${BIN_DST}/gamescope" --backend headless -W 1280 -H 720 -w 1280 -h 720 -- true < /dev/null

echo "==> Done! Patched gamescope and libliftoff installed to ${BIN_DST} and ${LIB_DST}"
