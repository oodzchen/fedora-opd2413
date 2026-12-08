#!/system/bin/sh
# OPD2413 cross-device network share root helper (runs on rooted Android via su)
set -u

PATH="/system/bin:/system/xbin:/vendor/bin:${PATH:-}"
IPT="iptables -w 2"
IP6T="ip6tables -w 2"
STATE_IPFWD="/dev/.opdlink_ipfwd_orig"
STATE_IP6FWD="/dev/.opdlink_ip6fwd_orig"
STATE_P2P_IF="/dev/.opdlink_p2p_if"
STATE_P2P_IP="/dev/.opdlink_p2p_ip"
STATE_OUT_IF="/dev/.opdlink_out_if"
STATE_TABLE="/dev/.opdlink_table_id"
STATE_V6_OUT_IF="/dev/.opdlink_v6_out_if"
STATE_V6_TABLE="/dev/.opdlink_v6_table_id"
STATE_V6_ADDR="/dev/.opdlink_v6_addr"
STATE_TABLET_LL="/dev/.opdlink_tablet_ll"
STATE_V4_DIRTY="/dev/.opdlink_v4_dirty"
STATE_V6_DIRTY="/dev/.opdlink_v6_dirty"
STATE_V6NAT="/dev/.opdlink_v6nat_ok"
OPD_RT_TABLE="2413"
OPD_PREF_LOCAL="50"
OPD_PREF_FWD="51"
OPD_PREF_TMP="52"
ENSURE_CHANGED=0

log_err() {
    echo "ERR: $*" >&2
}

lookup_rt_table() {
    target="$1"
    [ -n "$target" ] || return 1
    [ -r /data/misc/net/rt_tables ] || return 1
    while read -r tid tname _rest; do
        case "$tid" in
            ""|\#*) continue ;;
        esac
        if [ "$tname" = "$target" ]; then
            echo "$tid"
            return 0
        fi
    done < /data/misc/net/rt_tables
    return 1
}

find_table_def_dev() {
    tid="$1"
    [ -n "$tid" ] || return 1
    ip -4 route show table "$tid" 2>/dev/null | while read -r line; do
        case "$line" in
            default\ *)
                prev=""
                for tok in $line; do
                    if [ "$prev" = "dev" ]; then
                        echo "$tok"
                        return 0
                    fi
                    prev="$tok"
                done
                ;;
        esac
    done
    return 1
}

resolve_upstream() {
    req="$1"
    [ -n "$req" ] && [ "$req" != "none" ] || return 1

    # Prefer 464XLAT stacked interface when present (IPv6-only cellular networks)
    case "$req" in
        v4-*) ;;
        *)
            v4cand="v4-${req}"
            tid="$(lookup_rt_table "$v4cand" || true)"
            if [ -n "$tid" ]; then
                defdev="$(find_table_def_dev "$tid" || true)"
                if [ -n "$defdev" ]; then
                    echo "$defdev $tid"
                    return 0
                fi
            fi
            ;;
    esac

    tid="$(lookup_rt_table "$req" || true)"
    if [ -z "$tid" ]; then
        case "$req" in
            v4-*)
                tid="$(lookup_rt_table "${req#v4-}" || true)"
                ;;
        esac
    fi
    if [ -n "$tid" ]; then
        defdev="$(find_table_def_dev "$tid" || true)"
        if [ -n "$defdev" ]; then
            echo "$defdev $tid"
            return 0
        fi
        # Some Android versions route default via main/per-netid without 'dev' repeated
        if ip -4 route show table "$tid" 2>/dev/null | grep -q '^default '; then
            echo "$req $tid"
            return 0
        fi
    fi
    return 1
}

scan_p2p_ip_lines() {
    while read -r _idx ifc _fam cidr _rest; do
        case "$cidr" in
            192.168.49.*)
                echo "$ifc ${cidr%%/*}"
                return 0
                ;;
        esac
    done
    return 1
}

find_p2p_ip() {
    res="$(ip -o -4 addr show dev p2p0 2>/dev/null | scan_p2p_ip_lines || true)"
    if [ -n "$res" ]; then
        echo "$res"
        return 0
    fi
    res="$(ip -o -4 addr show 2>/dev/null | scan_p2p_ip_lines || true)"
    if [ -n "$res" ]; then
        echo "$res"
        return 0
    fi
    return 1
}

find_table_v6_def_dev() {
    tid="$1"
    [ -n "$tid" ] || return 1
    ip -6 route show table "$tid" 2>/dev/null | while read -r line; do
        case "$line" in
            default\ *)
                prev=""
                for tok in $line; do
                    if [ "$prev" = "dev" ]; then
                        echo "$tok"
                        return 0
                    fi
                    prev="$tok"
                done
                ;;
        esac
    done
    return 1
}

resolve_v6_upstream() {
    req="${1#v4-}"
    [ -n "$req" ] && [ "$req" != "none" ] || return 1
    tid="$(lookup_rt_table "$req" || true)"
    if [ -n "$tid" ]; then
        defdev="$(find_table_v6_def_dev "$tid" || true)"
        if [ -n "$defdev" ]; then
            echo "$defdev $tid"
            return 0
        fi
        if ip -6 route show table "$tid" 2>/dev/null | grep -q '^default '; then
            echo "$req $tid"
            return 0
        fi
    fi
    return 1
}

find_p2p_v6_ll() {
    ifc="$1"
    [ -n "$ifc" ] || return 1
    ip -o -6 addr show dev "$ifc" scope link 2>/dev/null | while read -r line; do
        case "$line" in
            *tentative*) continue ;;
        esac
        for tok in $line; do
            case "$tok" in
                fe80:*)
                    echo "${tok%%/*}"
                    return 0
                    ;;
            esac
        done
    done
    return 1
}

wait_p2p_v6_ll() {
    ifc="$1"
    j=0
    while [ "$j" -lt 20 ]; do
        ll="$(find_p2p_v6_ll "$ifc" || true)"
        if [ -n "$ll" ]; then
            echo "$ll"
            return 0
        fi
        j=$((j + 1))
        sleep 0.05
    done
    return 1
}

get_sta_freq() {
    # Do not fall back to wpa_cli: SELinux blocks hal_wifi_supplicant_default replies
    # to su contexts and makes every wpa_cli call hang for ~10s until timeout.
    if command -v iw >/dev/null 2>&1; then
        f="$(iw dev wlan0 link 2>/dev/null | sed -n 's/.*freq:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n1)"
        if [ -n "$f" ] && [ "$f" -ge 2400 ] 2>/dev/null; then
            echo "$f"
            return 0
        fi
    fi
    if command -v dumpsys >/dev/null 2>&1; then
        f="$(dumpsys wifi 2>/dev/null | sed -n 's/.*mWifiInfo .*Frequency: \([0-9][0-9]*\)MHz.*/\1/p' | head -n1)"
        if [ -n "$f" ] && [ "$f" -ge 2400 ] 2>/dev/null; then
            echo "$f"
            return 0
        fi
    fi
    return 1
}

get_p2p_cur_state() {
    dumpsys wifip2p 2>/dev/null | sed -n 's/.*curState=\([A-Za-z0-9_]*\).*/\1/p' | head -n1
}

ensure_jump_top() {
    ipt_bin="$1"
    tbl="$2"
    builtin="$3"
    target="$4"

    first="$($ipt_bin -t "$tbl" -S "$builtin" 1 2>/dev/null || true)"
    if [ "$first" = "-A ${builtin} -j ${target}" ]; then
        return 0
    fi
    while $ipt_bin -t "$tbl" -D "$builtin" -j "$target" >/dev/null 2>&1; do :; done
    if $ipt_bin -t "$tbl" -I "$builtin" 1 -j "$target" >/dev/null 2>&1; then
        ENSURE_CHANGED=1
        return 0
    fi
    return 1
}

remove_chain() {
    ipt_bin="$1"
    tbl="$2"
    builtin="$3"
    target="$4"

    while $ipt_bin -t "$tbl" -D "$builtin" -j "$target" >/dev/null 2>&1; do :; done
    $ipt_bin -t "$tbl" -F "$target" >/dev/null 2>&1 || true
    $ipt_bin -t "$tbl" -X "$target" >/dev/null 2>&1 || true
}

has_v4_local_rule() {
    found="$(ip -4 rule show 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            "${OPD_PREF_LOCAL}:"*"to 192.168.49.0/24 lookup ${OPD_RT_TABLE}"|"${OPD_PREF_LOCAL}:"*"to 192.168.49.0/24 lookup ${OPD_RT_TABLE} "*)
                echo 1
                break
                ;;
        esac
    done)"
    [ "$found" = "1" ]
}

has_v4_fwd_rule() {
    p2p_if="$1"
    table_id="$2"
    out_if="$3"
    found="$(ip -4 rule show 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            "${OPD_PREF_FWD}:"*"from 192.168.49.0/24"*"iif ${p2p_if} lookup ${table_id}"|\
            "${OPD_PREF_FWD}:"*"from 192.168.49.0/24"*"iif ${p2p_if} lookup ${table_id} "*|\
            "${OPD_PREF_FWD}:"*"from 192.168.49.0/24"*"iif ${p2p_if} lookup ${out_if}"|\
            "${OPD_PREF_FWD}:"*"from 192.168.49.0/24"*"iif ${p2p_if} lookup ${out_if} "*)
                echo 1
                break
                ;;
        esac
    done)"
    [ "$found" = "1" ]
}

ensure_v4_local_table_and_rule() {
    p2p_if="$1"
    p2p_ip="$2"

    if [ -n "$p2p_ip" ] && [ "$p2p_ip" != "none" ]; then
        ip -4 route replace 192.168.49.0/24 dev "$p2p_if" scope link src "$p2p_ip" table "$OPD_RT_TABLE" >/dev/null 2>&1 \
            || ip -4 route replace 192.168.49.0/24 dev "$p2p_if" scope link table "$OPD_RT_TABLE"
    else
        ip -4 route replace 192.168.49.0/24 dev "$p2p_if" scope link table "$OPD_RT_TABLE"
    fi

    if ! has_v4_local_rule; then
        while ip -4 rule del pref "$OPD_PREF_LOCAL" >/dev/null 2>&1; do :; done
        while ip -4 rule del pref 9996 >/dev/null 2>&1; do :; done
        ip -4 rule add pref "$OPD_PREF_LOCAL" to 192.168.49.0/24 lookup "$OPD_RT_TABLE"
        ENSURE_CHANGED=1
    fi
}

swap_v4_fwd_rule() {
    p2p_if="$1"
    table_id="$2"
    out_if="$3"

    if has_v4_fwd_rule "$p2p_if" "$table_id" "$out_if"; then
        return 0
    fi
    while ip -4 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
    ip -4 rule add pref "$OPD_PREF_TMP" iif "$p2p_if" from 192.168.49.0/24 lookup "$table_id"
    while ip -4 rule del pref "$OPD_PREF_FWD" >/dev/null 2>&1; do :; done
    while ip -4 rule del pref 9997 >/dev/null 2>&1; do :; done
    ip -4 rule add pref "$OPD_PREF_FWD" iif "$p2p_if" from 192.168.49.0/24 lookup "$table_id"
    while ip -4 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
    ENSURE_CHANGED=1
}

apply_v4_bypass_chains() {
    p2p_if="$1"
    if_missing_only="${2:-0}"

    if [ "$if_missing_only" -eq 0 ] || ! $IPT -t mangle -L opdlink_pre_mangle -n >/dev/null 2>&1; then
        $IPT -t mangle -N opdlink_pre_mangle >/dev/null 2>&1 || true
        $IPT -t mangle -F opdlink_pre_mangle
        $IPT -t mangle -A opdlink_pre_mangle -i "$p2p_if" -j ACCEPT
        $IPT -t mangle -A opdlink_pre_mangle -d 192.168.49.0/24 -j ACCEPT
        $IPT -t mangle -A opdlink_pre_mangle -m conntrack --ctorigsrc 192.168.49.0/24 -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IPT" mangle PREROUTING opdlink_pre_mangle

    if [ "$if_missing_only" -eq 0 ] || ! $IPT -t nat -L opdlink_pre_nat -n >/dev/null 2>&1; then
        $IPT -t nat -N opdlink_pre_nat >/dev/null 2>&1 || true
        $IPT -t nat -F opdlink_pre_nat
        $IPT -t nat -A opdlink_pre_nat -i "$p2p_if" -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IPT" nat PREROUTING opdlink_pre_nat

    if [ "$if_missing_only" -eq 0 ] || ! $IPT -t mangle -L opdlink_out_mangle -n >/dev/null 2>&1; then
        $IPT -t mangle -N opdlink_out_mangle >/dev/null 2>&1 || true
        $IPT -t mangle -F opdlink_out_mangle
        $IPT -t mangle -A opdlink_out_mangle -d 192.168.49.0/24 -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IPT" mangle OUTPUT opdlink_out_mangle

    if [ "$if_missing_only" -eq 0 ] || ! $IPT -t nat -L opdlink_out_nat -n >/dev/null 2>&1; then
        $IPT -t nat -N opdlink_out_nat >/dev/null 2>&1 || true
        $IPT -t nat -F opdlink_out_nat
        $IPT -t nat -A opdlink_out_nat -d 192.168.49.0/24 -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IPT" nat OUTPUT opdlink_out_nat

    if [ "$if_missing_only" -eq 0 ] || ! $IPT -t filter -L opdlink_out_filter -n >/dev/null 2>&1; then
        $IPT -t filter -N opdlink_out_filter >/dev/null 2>&1 || true
        $IPT -t filter -F opdlink_out_filter
        $IPT -t filter -A opdlink_out_filter -d 192.168.49.0/24 -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IPT" filter OUTPUT opdlink_out_filter
}

clear_rules_and_chains() {
    while ip -4 rule del pref "$OPD_PREF_LOCAL" >/dev/null 2>&1; do :; done
    while ip -4 rule del pref "$OPD_PREF_FWD" >/dev/null 2>&1; do :; done
    while ip -4 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
    while ip -4 rule del pref 9996 >/dev/null 2>&1; do :; done
    while ip -4 rule del pref 9997 >/dev/null 2>&1; do :; done
    ip -4 route flush table "$OPD_RT_TABLE" >/dev/null 2>&1 || true

    while $IPT -t filter -D tetherctrl_FORWARD -j opdlink_fwd >/dev/null 2>&1; do :; done
    remove_chain "$IPT" filter FORWARD opdlink_fwd

    while $IPT -t nat -D tetherctrl_nat_POSTROUTING -j opdlink_nat >/dev/null 2>&1; do :; done
    remove_chain "$IPT" nat POSTROUTING opdlink_nat

    remove_chain "$IPT" mangle PREROUTING opdlink_pre_mangle
    remove_chain "$IPT" nat PREROUTING opdlink_pre_nat
    remove_chain "$IPT" mangle OUTPUT opdlink_out_mangle
    remove_chain "$IPT" nat OUTPUT opdlink_out_nat
    remove_chain "$IPT" filter OUTPUT opdlink_out_filter
    rm -f "$STATE_V4_DIRTY"
}

v4_rules_maybe_dirty() {
    if [ -f "$STATE_V4_DIRTY" ]; then
        return 0
    fi
    if [ -f "$STATE_OUT_IF" ] && [ "$(cat "$STATE_OUT_IF" 2>/dev/null || echo none)" != "none" ]; then
        return 0
    fi
    return 1
}

apply_nat() {
    p2p_if="$1"
    upstream_req="$2"
    p2p_ip="${3:-}"
    if [ -z "$p2p_ip" ] && [ -f "$STATE_P2P_IP" ]; then
        p2p_ip="$(cat "$STATE_P2P_IP" 2>/dev/null || true)"
    fi
    if [ -z "$p2p_ip" ]; then
        p2p_info_cur="$(find_p2p_ip || true)"
        if [ -n "$p2p_info_cur" ]; then
            p2p_ip="${p2p_info_cur##* }"
        fi
    fi

    : > "$STATE_V4_DIRTY"
    apply_v4_bypass_chains "$p2p_if" 0
    ensure_v4_local_table_and_rule "$p2p_if" "$p2p_ip"

    resolved="$(resolve_upstream "$upstream_req" || true)"
    if [ -z "$resolved" ]; then
        # No physical upstream yet: keep P2P link, local control and bypass intact without stale NAT rules
        while ip -4 rule del pref "$OPD_PREF_FWD" >/dev/null 2>&1; do :; done
        while ip -4 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
        while ip -4 rule del pref 9997 >/dev/null 2>&1; do :; done
        while $IPT -t filter -D tetherctrl_FORWARD -j opdlink_fwd >/dev/null 2>&1; do :; done
        remove_chain "$IPT" filter FORWARD opdlink_fwd
        while $IPT -t nat -D tetherctrl_nat_POSTROUTING -j opdlink_nat >/dev/null 2>&1; do :; done
        remove_chain "$IPT" nat POSTROUTING opdlink_nat
        echo "none" > "$STATE_OUT_IF"
        echo "" > "$STATE_TABLE"
        echo "none"
        return 0
    fi

    out_if="${resolved%% *}"
    table_id="${resolved##* }"

    while $IPT -t filter -D tetherctrl_FORWARD -j opdlink_fwd >/dev/null 2>&1; do :; done
    $IPT -N opdlink_fwd >/dev/null 2>&1 || true
    $IPT -F opdlink_fwd
    $IPT -A opdlink_fwd -i "$p2p_if" -o "$out_if" -j ACCEPT
    $IPT -A opdlink_fwd -i "$out_if" -o "$p2p_if" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    ensure_jump_top "$IPT" filter FORWARD opdlink_fwd

    while $IPT -t nat -D tetherctrl_nat_POSTROUTING -j opdlink_nat >/dev/null 2>&1; do :; done
    $IPT -t nat -N opdlink_nat >/dev/null 2>&1 || true
    $IPT -t nat -F opdlink_nat
    $IPT -t nat -A opdlink_nat -s 192.168.49.0/24 -o "$out_if" -j MASQUERADE
    ensure_jump_top "$IPT" nat POSTROUTING opdlink_nat

    swap_v4_fwd_rule "$p2p_if" "$table_id" "$out_if"

    echo "$out_if" > "$STATE_OUT_IF"
    echo "$table_id" > "$STATE_TABLE"
    echo "$out_if"
    return 0
}

has_v6_local_rule() {
    tablet_v6="$1"
    found="$(ip -6 rule show 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            "${OPD_PREF_LOCAL}:"*"to ${tablet_v6} lookup ${OPD_RT_TABLE}"|\
            "${OPD_PREF_LOCAL}:"*"to ${tablet_v6} lookup ${OPD_RT_TABLE} "*|\
            "${OPD_PREF_LOCAL}:"*"to ${tablet_v6}/128 lookup ${OPD_RT_TABLE}"|\
            "${OPD_PREF_LOCAL}:"*"to ${tablet_v6}/128 lookup ${OPD_RT_TABLE} "*)
                echo 1
                break
                ;;
        esac
    done)"
    [ "$found" = "1" ]
}

has_v6_fwd_rule() {
    p2p_if="$1"
    v6_table_id="$2"
    v6_out_if="$3"
    found="$(ip -6 rule show 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            "${OPD_PREF_FWD}:"*"iif ${p2p_if} lookup ${v6_table_id}"|\
            "${OPD_PREF_FWD}:"*"iif ${p2p_if} lookup ${v6_table_id} "*|\
            "${OPD_PREF_FWD}:"*"iif ${p2p_if} lookup ${v6_out_if}"|\
            "${OPD_PREF_FWD}:"*"iif ${p2p_if} lookup ${v6_out_if} "*)
                echo 1
                break
                ;;
        esac
    done)"
    [ "$found" = "1" ]
}

ensure_v6_local_table_and_rule() {
    p2p_if="$1"
    tablet_v6="$2"
    tablet_ll="$3"

    if [ -n "$tablet_ll" ] && [ "$tablet_ll" != "none" ]; then
        ip -6 route replace "${tablet_v6}/128" via "$tablet_ll" dev "$p2p_if" table "$OPD_RT_TABLE"
    else
        ip -6 route replace "${tablet_v6}/128" dev "$p2p_if" table "$OPD_RT_TABLE"
    fi
    if ! has_v6_local_rule "$tablet_v6"; then
        while ip -6 rule del pref "$OPD_PREF_LOCAL" >/dev/null 2>&1; do :; done
        while ip -6 rule del pref 9996 >/dev/null 2>&1; do :; done
        ip -6 rule add pref "$OPD_PREF_LOCAL" to "${tablet_v6}/128" lookup "$OPD_RT_TABLE"
        ENSURE_CHANGED=1
    fi
}

swap_v6_fwd_rule() {
    p2p_if="$1"
    v6_table_id="$2"
    v6_out_if="$3"

    if has_v6_fwd_rule "$p2p_if" "$v6_table_id" "$v6_out_if"; then
        return 0
    fi
    while ip -6 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
    ip -6 rule add pref "$OPD_PREF_TMP" iif "$p2p_if" lookup "$v6_table_id"
    while ip -6 rule del pref "$OPD_PREF_FWD" >/dev/null 2>&1; do :; done
    while ip -6 rule del pref 9997 >/dev/null 2>&1; do :; done
    ip -6 rule add pref "$OPD_PREF_FWD" iif "$p2p_if" lookup "$v6_table_id"
    while ip -6 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
    ENSURE_CHANGED=1
}

apply_v6_bypass_chains() {
    p2p_if="$1"
    tablet_v6="$2"
    if_missing_only="${3:-0}"

    if [ "$if_missing_only" -eq 0 ] || ! $IP6T -t mangle -L opdlink_pre_mangle6 -n >/dev/null 2>&1; then
        $IP6T -t mangle -N opdlink_pre_mangle6 >/dev/null 2>&1 || true
        $IP6T -t mangle -F opdlink_pre_mangle6
        $IP6T -t mangle -A opdlink_pre_mangle6 -i "$p2p_if" -j ACCEPT
        $IP6T -t mangle -A opdlink_pre_mangle6 -d "${tablet_v6}/128" -j ACCEPT
        $IP6T -t mangle -A opdlink_pre_mangle6 -m conntrack --ctorigsrc "${tablet_v6}/128" -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IP6T" mangle PREROUTING opdlink_pre_mangle6

    if [ "$if_missing_only" -eq 0 ] || ! $IP6T -t mangle -L opdlink_out_mangle6 -n >/dev/null 2>&1; then
        $IP6T -t mangle -N opdlink_out_mangle6 >/dev/null 2>&1 || true
        $IP6T -t mangle -F opdlink_out_mangle6
        $IP6T -t mangle -A opdlink_out_mangle6 -d "${tablet_v6}/128" -j ACCEPT
        $IP6T -t mangle -A opdlink_out_mangle6 -o "$p2p_if" -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IP6T" mangle OUTPUT opdlink_out_mangle6

    if [ "$if_missing_only" -eq 0 ] || ! $IP6T -t filter -L opdlink_out_filter6 -n >/dev/null 2>&1; then
        $IP6T -t filter -N opdlink_out_filter6 >/dev/null 2>&1 || true
        $IP6T -t filter -F opdlink_out_filter6
        $IP6T -t filter -A opdlink_out_filter6 -d "${tablet_v6}/128" -j ACCEPT
        ENSURE_CHANGED=1
    fi
    ensure_jump_top "$IP6T" filter OUTPUT opdlink_out_filter6
}

clear_v6_rules_and_chains() {
    while ip -6 rule del pref "$OPD_PREF_LOCAL" >/dev/null 2>&1; do :; done
    while ip -6 rule del pref "$OPD_PREF_FWD" >/dev/null 2>&1; do :; done
    while ip -6 rule del pref "$OPD_PREF_TMP" >/dev/null 2>&1; do :; done
    while ip -6 rule del pref 9996 >/dev/null 2>&1; do :; done
    while ip -6 rule del pref 9997 >/dev/null 2>&1; do :; done
    ip -6 route flush table "$OPD_RT_TABLE" >/dev/null 2>&1 || true

    if [ -f "$STATE_V6_ADDR" ]; then
        old_v6="$(cat "$STATE_V6_ADDR" 2>/dev/null || true)"
        if [ -n "$old_v6" ]; then
            ip -6 route del "${old_v6}/128" table main >/dev/null 2>&1 || true
            if [ -f "$STATE_V6_OUT_IF" ]; then
                old_out="$(cat "$STATE_V6_OUT_IF" 2>/dev/null || true)"
                if [ -n "$old_out" ] && [ "$old_out" != "none" ]; then
                    ip -6 neigh del proxy "$old_v6" dev "$old_out" >/dev/null 2>&1 || true
                fi
            fi
        fi
    fi

    while $IP6T -t filter -D tetherctrl_FORWARD -j opdlink_fwd6 >/dev/null 2>&1; do :; done
    remove_chain "$IP6T" filter FORWARD opdlink_fwd6

    v6nat_cached="$(cat "$STATE_V6NAT" 2>/dev/null || true)"
    if [ "$v6nat_cached" != "0" ]; then
        remove_chain "$IP6T" nat POSTROUTING opdlink_nat6
        remove_chain "$IP6T" nat PREROUTING opdlink_pre_nat6
    fi

    remove_chain "$IP6T" mangle FORWARD opdlink_mangle6
    remove_chain "$IP6T" mangle PREROUTING opdlink_pre_mangle6
    remove_chain "$IP6T" mangle OUTPUT opdlink_out_mangle6
    remove_chain "$IP6T" filter OUTPUT opdlink_out_filter6
    rm -f "$STATE_V6_DIRTY"
}

v6_rules_maybe_dirty() {
    if [ -f "$STATE_V6_DIRTY" ]; then
        return 0
    fi
    if [ -f "$STATE_V6_OUT_IF" ] && [ "$(cat "$STATE_V6_OUT_IF" 2>/dev/null || echo none)" != "none" ]; then
        return 0
    fi
    return 1
}

apply_v6() {
    p2p_if="$1"
    v6_upstream_req="$2"
    tablet_v6="$3"
    tablet_ll="$4"

    if [ -z "$v6_upstream_req" ] || [ "$v6_upstream_req" = "none" ] \
        || [ -z "$tablet_v6" ] || [ "$tablet_v6" = "none" ]; then
        if v6_rules_maybe_dirty; then
            clear_v6_rules_and_chains
        fi
        echo "none" > "$STATE_V6_OUT_IF"
        echo "" > "$STATE_V6_TABLE"
        echo "" > "$STATE_V6_ADDR"
        echo "none"
        return 0
    fi

    resolved="$(resolve_v6_upstream "$v6_upstream_req" || true)"
    if [ -z "$resolved" ]; then
        if v6_rules_maybe_dirty; then
            clear_v6_rules_and_chains
        fi
        echo "none" > "$STATE_V6_OUT_IF"
        echo "" > "$STATE_V6_TABLE"
        echo "" > "$STATE_V6_ADDR"
        echo "none"
        return 0
    fi

    v6_out_if="${resolved%% *}"
    v6_table_id="${resolved##* }"

    # Clean stale /128 route or proxy NDP entry if tablet IPv6 or upstream interface changed
    if [ -f "$STATE_V6_ADDR" ]; then
        old_v6="$(cat "$STATE_V6_ADDR" 2>/dev/null || true)"
        old_out="$(cat "$STATE_V6_OUT_IF" 2>/dev/null || echo none)"
        if [ -n "$old_v6" ]; then
            if [ "$old_v6" != "$tablet_v6" ]; then
                ip -6 route del "${old_v6}/128" table "$OPD_RT_TABLE" >/dev/null 2>&1 || true
                ip -6 route del "${old_v6}/128" table main >/dev/null 2>&1 || true
            fi
            if [ -n "$old_out" ] && [ "$old_out" != "none" ] && { [ "$old_v6" != "$tablet_v6" ] || [ "$old_out" != "$v6_out_if" ]; }; then
                ip -6 neigh del proxy "$old_v6" dev "$old_out" >/dev/null 2>&1 || true
            fi
        fi
    fi

    : > "$STATE_V6_DIRTY"

    echo 0 > "/proc/sys/net/ipv6/conf/${p2p_if}/disable_ipv6" 2>/dev/null || true
    echo 2 > "/proc/sys/net/ipv6/conf/${v6_out_if}/accept_ra" 2>/dev/null || true
    if [ ! -f "$STATE_IP6FWD" ]; then
        cat /proc/sys/net/ipv6/conf/all/forwarding > "$STATE_IP6FWD" 2>/dev/null || echo 0 > "$STATE_IP6FWD"
    fi
    echo 1 > /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || true
    echo 1 > "/proc/sys/net/ipv6/conf/${p2p_if}/forwarding" 2>/dev/null || true
    echo 1 > "/proc/sys/net/ipv6/conf/${v6_out_if}/forwarding" 2>/dev/null || true

    apply_v6_bypass_chains "$p2p_if" "$tablet_v6" 0

    while $IP6T -t filter -D tetherctrl_FORWARD -j opdlink_fwd6 >/dev/null 2>&1; do :; done
    $IP6T -N opdlink_fwd6 >/dev/null 2>&1 || true
    $IP6T -F opdlink_fwd6
    $IP6T -A opdlink_fwd6 -i "$p2p_if" -o "$v6_out_if" -j ACCEPT
    $IP6T -A opdlink_fwd6 -i "$v6_out_if" -o "$p2p_if" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    $IP6T -A opdlink_fwd6 -i "$v6_out_if" -o "$p2p_if" -p ipv6-icmp -j ACCEPT
    ensure_jump_top "$IP6T" filter FORWARD opdlink_fwd6

    if $IP6T -t mangle -N opdlink_mangle6 >/dev/null 2>&1 || $IP6T -t mangle -L opdlink_mangle6 -n >/dev/null 2>&1; then
        $IP6T -t mangle -F opdlink_mangle6 >/dev/null 2>&1 || true
        if $IP6T -t mangle -A opdlink_mangle6 -o "$v6_out_if" -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu >/dev/null 2>&1; then
            ensure_jump_top "$IP6T" mangle FORWARD opdlink_mangle6 || true
        fi
    fi

    nat6_ok=0
    v6nat_cached="$(cat "$STATE_V6NAT" 2>/dev/null || true)"
    if [ "$v6nat_cached" != "0" ]; then
        if $IP6T -t nat -N opdlink_nat6 >/dev/null 2>&1 || $IP6T -t nat -L opdlink_nat6 -n >/dev/null 2>&1; then
            if $IP6T -t nat -F opdlink_nat6 >/dev/null 2>&1 \
                && $IP6T -t nat -A opdlink_nat6 -s "${tablet_v6}/128" -o "$v6_out_if" -j MASQUERADE >/dev/null 2>&1 \
                && ensure_jump_top "$IP6T" nat POSTROUTING opdlink_nat6; then
                $IP6T -t nat -N opdlink_pre_nat6 >/dev/null 2>&1 || true
                $IP6T -t nat -F opdlink_pre_nat6 >/dev/null 2>&1 || true
                $IP6T -t nat -A opdlink_pre_nat6 -i "$p2p_if" -j ACCEPT >/dev/null 2>&1 || true
                ensure_jump_top "$IP6T" nat PREROUTING opdlink_pre_nat6 || true
                nat6_ok=1
                echo 1 > "$STATE_V6NAT" 2>/dev/null || true
            else
                remove_chain "$IP6T" nat POSTROUTING opdlink_nat6
                remove_chain "$IP6T" nat PREROUTING opdlink_pre_nat6
                echo 0 > "$STATE_V6NAT" 2>/dev/null || true
            fi
        else
            echo 0 > "$STATE_V6NAT" 2>/dev/null || true
        fi
    fi

    if [ "$nat6_ok" -eq 0 ]; then
        echo 1 > "/proc/sys/net/ipv6/conf/${v6_out_if}/proxy_ndp" 2>/dev/null || true
        ip -6 neigh replace proxy "$tablet_v6" dev "$v6_out_if" >/dev/null 2>&1 || true
    fi

    ensure_v6_local_table_and_rule "$p2p_if" "$tablet_v6" "$tablet_ll"
    swap_v6_fwd_rule "$p2p_if" "$v6_table_id" "$v6_out_if"

    echo "$v6_out_if" > "$STATE_V6_OUT_IF"
    echo "$v6_table_id" > "$STATE_V6_TABLE"
    echo "$tablet_v6" > "$STATE_V6_ADDR"
    echo "${tablet_ll:-none}" > "$STATE_TABLET_LL"
    echo "$v6_out_if"
    return 0
}

cmd_cancel() {
    cmd wifip2p stop-peer-discovery >/dev/null 2>&1 || true
    cmd wifip2p cancel-connect >/dev/null 2>&1 || true
    cmd wifip2p remove-group >/dev/null 2>&1 || true
}

cmd_down() {
    clear_rules_and_chains
    clear_v6_rules_and_chains
    if [ -f "$STATE_IPFWD" ]; then
        orig="$(cat "$STATE_IPFWD" 2>/dev/null || echo 0)"
        if [ "$orig" = "0" ] || [ "$orig" = "1" ]; then
            echo "$orig" > /proc/sys/net/ipv4/ip_forward 2>/dev/null || true
        fi
    fi
    if [ -f "$STATE_IP6FWD" ]; then
        orig6="$(cat "$STATE_IP6FWD" 2>/dev/null || echo 0)"
        if [ "$orig6" = "0" ] || [ "$orig6" = "1" ]; then
            echo "$orig6" > /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || true
        fi
    fi
    rm -f "$STATE_IPFWD" "$STATE_IP6FWD" "$STATE_P2P_IF" "$STATE_P2P_IP" "$STATE_OUT_IF" "$STATE_TABLE" \
          "$STATE_V6_OUT_IF" "$STATE_V6_TABLE" "$STATE_V6_ADDR" "$STATE_TABLET_LL"
    cmd_cancel
    echo "OK down"
}

reset_p2p_stack() {
    cmd wifip2p stop-peer-discovery >/dev/null 2>&1 || true
    cmd wifip2p cancel-connect >/dev/null 2>&1 || true
    cmd wifip2p remove-group >/dev/null 2>&1 || true
    cmd wifip2p deinit >/dev/null 2>&1 || true
    w=0
    while [ "$w" -lt 12 ]; do
        st="$(get_p2p_cur_state || true)"
        case "$st" in
            ""|P2pDisabledState) break ;;
        esac
        sleep 0.15
        w=$((w + 1))
    done
    cmd wifip2p init >/dev/null 2>&1 || true
    w=0
    while [ "$w" -lt 15 ]; do
        sleep 0.15
        st="$(get_p2p_cur_state || true)"
        case "$st" in
            ""|P2pDisabledState|P2pDisablingState|P2pEnablingState) ;;
            *) break ;;
        esac
        w=$((w + 1))
    done
}

ensure_p2p_ready() {
    force_reset="${1:-0}"
    if [ -d /proc/sys/net/ipv6/conf/p2p0 ]; then
        echo 0 > /proc/sys/net/ipv6/conf/p2p0/disable_ipv6 2>/dev/null || true
        echo 0 > /proc/sys/net/ipv6/conf/p2p0/dad_transmits 2>/dev/null || true
        echo 0 > /proc/sys/net/ipv6/conf/p2p0/accept_dad 2>/dev/null || true
    fi
    if [ "$force_reset" = "1" ] || [ "$force_reset" = "reset" ]; then
        reset_p2p_stack
    fi
    st="$(get_p2p_cur_state || true)"
    case "$st" in
        ""|P2pDisabledState|P2pDisablingState|P2pEnablingState)
            cmd wifip2p init >/dev/null 2>&1 || true
            w=0
            while [ "$w" -lt 15 ]; do
                sleep 0.15
                st="$(get_p2p_cur_state || true)"
                case "$st" in
                    ""|P2pDisabledState|P2pDisablingState|P2pEnablingState) ;;
                    *) break ;;
                esac
                w=$((w + 1))
            done
            ;;
    esac
    if [ "$st" != "InactiveState" ]; then
        cmd wifip2p cancel-connect >/dev/null 2>&1 || true
        cmd wifip2p remove-group >/dev/null 2>&1 || true
        w=0
        while [ "$w" -lt 10 ]; do
            st="$(get_p2p_cur_state || true)"
            case "$st" in
                OngoingGroupRemovalState|GroupCreatedState)
                    sleep 0.12
                    ;;
                *)
                    break
                    ;;
            esac
            w=$((w + 1))
        done
    fi
    cmd wifip2p stop-peer-discovery >/dev/null 2>&1 || true
}

cmd_up() {
    ssid="${1:-}"
    psk="${2:-}"
    freq="${3:-2462}"
    upstream_req="${4:-none}"
    v6_upstream_req="${5:-none}"
    tablet_v6="${6:-none}"
    tablet_ll="${7:-none}"
    reset_p2p="${8:-0}"

    if [ -z "$ssid" ] || [ -z "$psk" ]; then
        log_err "missing ssid or psk"
        exit 2
    fi

    if v4_rules_maybe_dirty; then
        clear_rules_and_chains
    fi
    if v6_rules_maybe_dirty; then
        clear_v6_rules_and_chains
    fi
    ensure_p2p_ready "$reset_p2p"

    if ! conn_out="$(cmd wifip2p connect-with-config "$ssid" "$psk" "$freq" false 2>&1)"; then
        sta_freq="$(get_sta_freq || echo 0)"
        log_err "wifip2p connect-with-config failed (sta_freq=${sta_freq}): ${conn_out}"
        cmd_cancel
        exit 1
    fi

    p2p_info=""
    seen_negotiating=0
    early_fail=""
    start_s="$(date +%s 2>/dev/null || echo 0)"
    i=0
    while [ "$i" -lt 140 ]; do
        p2p_info="$(find_p2p_ip || true)"
        if [ -n "$p2p_info" ]; then
            break
        fi
        now_s="$(date +%s 2>/dev/null || echo 0)"
        elapsed=0
        if [ "$start_s" -gt 0 ] 2>/dev/null && [ "$now_s" -ge "$start_s" ] 2>/dev/null; then
            elapsed=$((now_s - start_s))
        fi
        if [ "$elapsed" -ge 16 ]; then
            break
        fi
        if [ "$i" -ge 8 ] && [ $((i % 8)) -eq 0 ]; then
            cur_state="$(get_p2p_cur_state || true)"
            case "$cur_state" in
                GroupNegotiationState|ProvisionDiscoveryState|OngoingGroupRemovalState|FrequencyConflictState)
                    seen_negotiating=1
                    ;;
                InactiveState|P2pDisabledState)
                    if [ "$seen_negotiating" -eq 1 ] || [ "$elapsed" -ge 5 ] || [ "$i" -ge 35 ]; then
                        early_fail="$cur_state"
                        break
                    fi
                    ;;
            esac
        fi
        i=$((i + 1))
        if [ "$i" -le 25 ]; then
            sleep 0.06
        else
            sleep 0.15
        fi
    done

    if [ -z "$p2p_info" ]; then
        sta_freq="$(get_sta_freq || echo 0)"
        if [ -n "$early_fail" ]; then
            log_err "p2p group formation failed (state=${early_fail}, freq=${freq}, sta_freq=${sta_freq})"
        else
            log_err "timed out waiting for 192.168.49.x on p2p (freq=${freq}, sta_freq=${sta_freq})"
        fi
        cmd_cancel
        exit 1
    fi

    p2p_if="${p2p_info%% *}"
    p2p_ip="${p2p_info##* }"
    echo "$p2p_if" > "$STATE_P2P_IF"
    echo "$p2p_ip" > "$STATE_P2P_IP"

    iw dev "$p2p_if" set power_save off >/dev/null 2>&1 || true
    echo 0 > "/proc/sys/net/ipv4/conf/${p2p_if}/rp_filter" 2>/dev/null || true
    echo 0 > "/proc/sys/net/ipv6/conf/${p2p_if}/dad_transmits" 2>/dev/null || true
    echo 0 > "/proc/sys/net/ipv6/conf/${p2p_if}/accept_dad" 2>/dev/null || true

    if [ ! -f "$STATE_IPFWD" ]; then
        cat /proc/sys/net/ipv4/ip_forward > "$STATE_IPFWD"
    fi
    echo 1 > /proc/sys/net/ipv4/ip_forward

    out_if="$(apply_nat "$p2p_if" "$upstream_req" "$p2p_ip")"
    p2p_v6_ll="$(wait_p2p_v6_ll "$p2p_if" || true)"
    v6_out="$(apply_v6 "$p2p_if" "$v6_upstream_req" "$tablet_v6" "$tablet_ll")"
    echo "OK ${p2p_ip} ${out_if} ${p2p_v6_ll:-none} ${v6_out:-none}"
}

cmd_switch() {
    upstream_req="${1:-none}"
    v6_upstream_req="${2:-none}"
    tablet_v6="${3:-none}"
    tablet_ll="${4:-none}"
    p2p_if=""
    p2p_ip=""
    if [ -f "$STATE_P2P_IF" ]; then
        p2p_if="$(cat "$STATE_P2P_IF" 2>/dev/null || true)"
    fi
    if [ -f "$STATE_P2P_IP" ]; then
        p2p_ip="$(cat "$STATE_P2P_IP" 2>/dev/null || true)"
    fi
    if [ -z "$p2p_if" ] || [ -z "$p2p_ip" ]; then
        p2p_info="$(find_p2p_ip || true)"
        if [ -n "$p2p_info" ]; then
            [ -n "$p2p_if" ] || p2p_if="${p2p_info%% *}"
            [ -n "$p2p_ip" ] || p2p_ip="${p2p_info##* }"
        fi
    fi
    if [ -z "$p2p_if" ]; then
        log_err "no active p2p interface"
        exit 1
    fi
    if [ -n "$p2p_ip" ]; then
        echo "$p2p_ip" > "$STATE_P2P_IP"
    fi
    if [ "$tablet_ll" = "none" ] && [ -f "$STATE_TABLET_LL" ]; then
        tablet_ll="$(cat "$STATE_TABLET_LL" 2>/dev/null || echo none)"
    fi
    out_if="$(apply_nat "$p2p_if" "$upstream_req" "$p2p_ip")"
    p2p_v6_ll="$(find_p2p_v6_ll "$p2p_if" || true)"
    v6_out="$(apply_v6 "$p2p_if" "$v6_upstream_req" "$tablet_v6" "$tablet_ll")"
    echo "OK switch ${out_if} ${p2p_v6_ll:-none} ${v6_out:-none}"
}

cmd_ensure_top() {
    ENSURE_CHANGED=0
    p2p_if=""
    p2p_ip=""
    if [ -f "$STATE_P2P_IF" ]; then
        p2p_if="$(cat "$STATE_P2P_IF" 2>/dev/null || true)"
    fi
    if [ -f "$STATE_P2P_IP" ]; then
        p2p_ip="$(cat "$STATE_P2P_IP" 2>/dev/null || true)"
    fi
    if [ -z "$p2p_if" ] || [ -z "$p2p_ip" ]; then
        p2p_info="$(find_p2p_ip || true)"
        if [ -n "$p2p_info" ]; then
            [ -n "$p2p_if" ] || p2p_if="${p2p_info%% *}"
            [ -n "$p2p_ip" ] || p2p_ip="${p2p_info##* }"
        fi
    fi
    if [ -z "$p2p_if" ]; then
        echo "OK ensure-top noop"
        return 0
    fi

    apply_v4_bypass_chains "$p2p_if" 1
    ensure_v4_local_table_and_rule "$p2p_if" "$p2p_ip"

    out_if="$(cat "$STATE_OUT_IF" 2>/dev/null || echo none)"
    table_id="$(cat "$STATE_TABLE" 2>/dev/null || true)"
    if [ -n "$out_if" ] && [ "$out_if" != "none" ] && [ -n "$table_id" ]; then
        if ! $IPT -t filter -L opdlink_fwd -n >/dev/null 2>&1; then
            $IPT -N opdlink_fwd >/dev/null 2>&1 || true
            $IPT -F opdlink_fwd
            $IPT -A opdlink_fwd -i "$p2p_if" -o "$out_if" -j ACCEPT
            $IPT -A opdlink_fwd -i "$out_if" -o "$p2p_if" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
            ENSURE_CHANGED=1
        fi
        ensure_jump_top "$IPT" filter FORWARD opdlink_fwd

        if ! $IPT -t nat -L opdlink_nat -n >/dev/null 2>&1; then
            $IPT -t nat -N opdlink_nat >/dev/null 2>&1 || true
            $IPT -t nat -F opdlink_nat
            $IPT -t nat -A opdlink_nat -s 192.168.49.0/24 -o "$out_if" -j MASQUERADE
            ENSURE_CHANGED=1
        fi
        ensure_jump_top "$IPT" nat POSTROUTING opdlink_nat

        swap_v4_fwd_rule "$p2p_if" "$table_id" "$out_if"
    fi

    v6_out_if="$(cat "$STATE_V6_OUT_IF" 2>/dev/null || echo none)"
    v6_table_id="$(cat "$STATE_V6_TABLE" 2>/dev/null || true)"
    tablet_v6="$(cat "$STATE_V6_ADDR" 2>/dev/null || true)"
    tablet_ll="$(cat "$STATE_TABLET_LL" 2>/dev/null || echo none)"
    if [ -n "$v6_out_if" ] && [ "$v6_out_if" != "none" ] && [ -n "$v6_table_id" ] && [ -n "$tablet_v6" ]; then
        apply_v6_bypass_chains "$p2p_if" "$tablet_v6" 1
        if ! $IP6T -t filter -L opdlink_fwd6 -n >/dev/null 2>&1; then
            $IP6T -N opdlink_fwd6 >/dev/null 2>&1 || true
            $IP6T -F opdlink_fwd6
            $IP6T -A opdlink_fwd6 -i "$p2p_if" -o "$v6_out_if" -j ACCEPT
            $IP6T -A opdlink_fwd6 -i "$v6_out_if" -o "$p2p_if" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
            $IP6T -A opdlink_fwd6 -i "$v6_out_if" -o "$p2p_if" -p ipv6-icmp -j ACCEPT
            ENSURE_CHANGED=1
        fi
        ensure_jump_top "$IP6T" filter FORWARD opdlink_fwd6

        if $IP6T -t mangle -L opdlink_mangle6 -n >/dev/null 2>&1; then
            ensure_jump_top "$IP6T" mangle FORWARD opdlink_mangle6 || true
        fi

        v6nat_cached="$(cat "$STATE_V6NAT" 2>/dev/null || true)"
        if [ "$v6nat_cached" = "1" ]; then
            if $IP6T -t nat -L opdlink_nat6 -n >/dev/null 2>&1; then
                ensure_jump_top "$IP6T" nat POSTROUTING opdlink_nat6 || true
            fi
            if $IP6T -t nat -L opdlink_pre_nat6 -n >/dev/null 2>&1; then
                ensure_jump_top "$IP6T" nat PREROUTING opdlink_pre_nat6 || true
            fi
        fi

        ensure_v6_local_table_and_rule "$p2p_if" "$tablet_v6" "$tablet_ll"
        swap_v6_fwd_rule "$p2p_if" "$v6_table_id" "$v6_out_if"
    fi

    echo "OK ensure-top changed=${ENSURE_CHANGED}"
}

cmd_status() {
    p2p_info="$(find_p2p_ip || true)"
    out_if="$(cat "$STATE_OUT_IF" 2>/dev/null || echo none)"
    tid="$(cat "$STATE_TABLE" 2>/dev/null || echo none)"
    fwd="$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo '?')"
    v6_out="$(cat "$STATE_V6_OUT_IF" 2>/dev/null || echo none)"
    v6_addr="$(cat "$STATE_V6_ADDR" 2>/dev/null || echo none)"
    echo "p2p=${p2p_info:-none} out=${out_if} table=${tid} ip_forward=${fwd} v6_out=${v6_out} v6_addr=${v6_addr}"
}

cmd_sta_freq() {
    f="$(get_sta_freq || echo 0)"
    echo "${f:-0}"
}

clear_adb_fw() {
    while $IPT -D INPUT -p tcp --dport 5555 -j opdlink_adb >/dev/null 2>&1; do :; done
    $IPT -F opdlink_adb >/dev/null 2>&1 || true
    $IPT -X opdlink_adb >/dev/null 2>&1 || true
    while $IP6T -D INPUT -p tcp --dport 5555 -j opdlink_adb6 >/dev/null 2>&1; do :; done
    $IP6T -F opdlink_adb6 >/dev/null 2>&1 || true
    $IP6T -X opdlink_adb6 >/dev/null 2>&1 || true
}

cmd_adb_on() {
    clear_adb_fw
    $IPT -N opdlink_adb >/dev/null 2>&1 || true
    $IPT -F opdlink_adb
    $IPT -A opdlink_adb -i p2p+ -s 192.168.49.1 -j ACCEPT
    $IPT -A opdlink_adb -j DROP
    $IPT -I INPUT 1 -p tcp --dport 5555 -j opdlink_adb

    $IP6T -N opdlink_adb6 >/dev/null 2>&1 || true
    $IP6T -F opdlink_adb6
    $IP6T -A opdlink_adb6 -j DROP
    $IP6T -I INPUT 1 -p tcp --dport 5555 -j opdlink_adb6

    setprop service.adb.tcp.port 5555
    stop adbd
    start adbd
    echo "OK adb-on"
}

cmd_adb_off() {
    setprop service.adb.tcp.port -1
    stop adbd
    start adbd
    clear_adb_fw
    echo "OK adb-off"
}

cmd_adb_status() {
    port="$(getprop service.adb.tcp.port 2>/dev/null || true)"
    running="$(getprop init.svc.adbd 2>/dev/null || true)"
    fw="off"
    if $IPT -C INPUT -p tcp --dport 5555 -j opdlink_adb >/dev/null 2>&1; then
        fw="p2p-only"
    fi
    echo "port=${port:-unset} adbd=${running:-unknown} fw=${fw}"
}

case "${1:-}" in
    up)
        shift
        cmd_up "$@"
        ;;
    switch)
        shift
        cmd_switch "$@"
        ;;
    down)
        cmd_down
        ;;
    ensure-top)
        cmd_ensure_top
        ;;
    cancel)
        cmd_cancel
        echo "OK cancel"
        ;;
    status)
        cmd_status
        ;;
    sta-freq)
        cmd_sta_freq
        ;;
    adb-on)
        cmd_adb_on
        ;;
    adb-off)
        cmd_adb_off
        ;;
    adb-status)
        cmd_adb_status
        ;;
    *)
        log_err "usage: helper.sh {up <ssid> <psk> <freq> <upstream> [v6_upstream] [tablet_v6] [tablet_ll] [reset_p2p]|switch <upstream> [v6_upstream] [tablet_v6] [tablet_ll]|ensure-top|down|status|sta-freq|adb-on|adb-off|adb-status}"
        exit 2
        ;;
esac
