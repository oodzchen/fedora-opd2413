#!/bin/bash
# Offline verification for opd2413-audio WirePlumber Bluetooth audio policy:
#   1. Run pure Lua state machine unit tests under wpexec.
#   2. Validate Lua syntax of bt-audio-policy.lua and opd2413-bt-policy-core.lua.
#   3. Validate WirePlumber SPA-JSON config parsing of 60-opd2413-bt-audio.conf
#      and verify there is no circular component dependency with wireplumber.conf.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
wp_dir="${repo}/device/audio/wireplumber"

tmpdir=$(mktemp -d)
trap 'rm -rf "${tmpdir}"' EXIT

mkdir -p "${tmpdir}/scripts/lib" "${tmpdir}/scripts/opd2413" "${tmpdir}/wireplumber.conf.d"
cp "${wp_dir}/opd2413-bt-policy-core.lua" "${tmpdir}/scripts/lib/"
cp "${wp_dir}/bt-audio-policy.lua" "${tmpdir}/scripts/opd2413/"
cp "${wp_dir}/60-opd2413-bt-audio.conf" "${tmpdir}/wireplumber.conf.d/"

echo "=== 1. Running state machine unit tests via wpexec ==="
CI=true timeout -k 5s 30s env WIREPLUMBER_DATA_DIR="${tmpdir}" \
    wpexec "${repo}/tests/bt-audio-policy-test.lua" < /dev/null

echo "=== 2. Checking Lua syntax via liblua ==="
python3 - "${wp_dir}/opd2413-bt-policy-core.lua" "${wp_dir}/bt-audio-policy.lua" <<'PY'
import ctypes
import ctypes.util
import sys

libname = ctypes.util.find_library("lua-5.5") or ctypes.util.find_library("lua-5.4") or ctypes.util.find_library("lua")
if not libname:
    for candidate in ("liblua-5.5.so", "liblua-5.4.so", "liblua.so.5.5", "liblua.so.5.4"):
        try:
            ctypes.CDLL(candidate)
            libname = candidate
            break
        except OSError:
            pass
if not libname:
    raise SystemExit("ERROR: liblua shared library not found")

lua = ctypes.CDLL(libname)
lua.luaL_newstate.restype = ctypes.c_void_p
lua.luaL_loadfilex.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
lua.luaL_loadfilex.restype = ctypes.c_int
lua.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lua.lua_tolstring.restype = ctypes.c_char_p
lua.lua_close.argtypes = [ctypes.c_void_p]

L = lua.luaL_newstate()
try:
    for path in sys.argv[1:]:
        rc = lua.luaL_loadfilex(L, path.encode(), b"t")
        if rc != 0:
            err = lua.lua_tolstring(L, -1, None)
            raise SystemExit(f"Lua syntax error in {path}: {err.decode(errors='replace')}")
        print(f"OK Lua syntax: {path}")
finally:
    lua.lua_close(L)
PY

echo "=== 3. Checking WirePlumber conf parsing & dependency rules ==="
python3 - "${wp_dir}/60-opd2413-bt-audio.conf" <<'PY'
import ctypes
import sys

conf_path = sys.argv[1]
libwp = ctypes.CDLL("libwireplumber-0.5.so.0")
libgobj = ctypes.CDLL("libgobject-2.0.so.0")
libgobj.g_object_unref.argtypes = [ctypes.c_void_p]
libwp.wp_spa_json_unref.argtypes = [ctypes.c_void_p]

libwp.wp_init.argtypes = [ctypes.c_int]
libwp.wp_init(0x7fffffff)

libwp.wp_conf_new.argtypes = [ctypes.c_char_p, ctypes.c_void_p]
libwp.wp_conf_new.restype = ctypes.c_void_p
libwp.wp_conf_open.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
libwp.wp_conf_open.restype = ctypes.c_int
libwp.wp_conf_get_section.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
libwp.wp_conf_get_section.restype = ctypes.c_void_p
libwp.wp_spa_json_to_string.argtypes = [ctypes.c_void_p]
libwp.wp_spa_json_to_string.restype = ctypes.c_char_p

class GError(ctypes.Structure):
    _fields_ = [("domain", ctypes.c_uint32), ("code", ctypes.c_int), ("message", ctypes.c_char_p)]

err = ctypes.c_void_p()
conf = libwp.wp_conf_new(conf_path.encode(), None)
assert conf, "wp_conf_new failed"
ok = libwp.wp_conf_open(conf, ctypes.byref(err))
if not ok:
    gerr = ctypes.cast(err, ctypes.POINTER(GError)).contents
    raise SystemExit(f"wp_conf_open failed: {gerr.message.decode()}")

for section in (b"wireplumber.settings", b"wireplumber.components", b"wireplumber.profiles"):
    sec = libwp.wp_conf_get_section(conf, section)
    assert sec, f"missing section {section.decode()}"
    raw = libwp.wp_spa_json_to_string(sec).decode()
    print(f"OK section {section.decode()}: {raw}")
    if section == b"wireplumber.components" and "support.standard-event-source" in raw:
        raise SystemExit("ERROR: hooks.* component must NOT require support.standard-event-source")
    libwp.wp_spa_json_unref(sec)

libgobj.g_object_unref(conf)
PY

echo "PASS: bt-audio-policy offline tests"
