%global debug_package %{nil}

Name:           opd2413-gaming
Version:        %{pkgver}
Release:        %{pkgrel}
Summary:        Gaming performance foundation for Fedora on OnePlus Pad 2 Pro (OPD2413)
License:        GPL-2.0-or-later
BuildArch:      noarch

Requires:       opd2413-device
Requires:       python3
Requires:       util-linux
Requires:       systemd
Requires:       systemd-udev
Recommends:     libappindicator
Recommends:     python3-pyside6

%description
Non-invasive gaming performance baseline for the OnePlus Pad 2 Pro (SM8750 /
Adreno 830) on Fedora 45: sysctl memory/RT-uclamp/network tuning, 16 ms GPU
devfreq polling and /dev/ntsync permissions, TEO cpuidle activation, Q6APM
PipeWire audio buffer floors, plus the opd-game launcher and fanless-safe
opd-power telemetry/profile/bypass-charging CLI.

%prep

%build

%install
install -D -m 0755 %{srcdir}/bin/opd-game %{buildroot}%{_bindir}/opd-game
install -D -m 0755 %{srcdir}/bin/opd-gaming %{buildroot}%{_bindir}/opd-gaming
install -D -m 0755 %{srcdir}/bin/opd-power %{buildroot}%{_bindir}/opd-power
install -D -m 0755 %{srcdir}/bin/steam %{buildroot}%{_bindir}/steam
install -D -m 0755 %{srcdir}/bin/steamos-session-select %{buildroot}%{_bindir}/steamos-session-select
install -D -m 0755 %{srcdir}/bin/steamos-priv-write %{buildroot}%{_bindir}/steamos-polkit-helpers/steamos-priv-write
install -D -m 0755 %{srcdir}/libexec/opd-gamemode-bt-sync %{buildroot}%{_libexecdir}/opd2413/opd-gamemode-bt-sync
install -D -m 0755 %{srcdir}/libexec/opd-gamemode-hotkeys %{buildroot}%{_libexecdir}/opd2413/opd-gamemode-hotkeys
install -D -m 0755 %{srcdir}/libexec/opd-gamemode-touchd %{buildroot}%{_libexecdir}/opd2413/opd-gamemode-touchd
install -D -m 0755 %{srcdir}/libexec/opd-gamemode-restore-power %{buildroot}%{_libexecdir}/opd2413/opd-gamemode-restore-power
install -D -m 0755 %{srcdir}/libexec/opd-gamemode-session %{buildroot}%{_libexecdir}/opd2413/opd-gamemode-session
install -D -m 0755 %{srcdir}/libexec/opd-gamemode-steam %{buildroot}%{_libexecdir}/opd2413/opd-gamemode-steam
install -D -m 0755 %{srcdir}/libexec/opd-session-switch %{buildroot}%{_libexecdir}/opd2413/opd-session-switch
install -D -m 0644 %{srcdir}/bluetooth/opd2413-main.conf %{buildroot}%{_sysconfdir}/bluetooth/opd2413-main.conf
install -D -m 0644 %{srcdir}/systemd-system/bluetooth.service.d/90-opd2413-bluetooth.conf %{buildroot}%{_prefix}/lib/systemd/system/bluetooth.service.d/90-opd2413-bluetooth.conf
install -D -m 0644 %{srcdir}/systemd-system/opd2413-gamemode-touch.socket %{buildroot}%{_prefix}/lib/systemd/system/opd2413-gamemode-touch.socket
install -D -m 0644 %{srcdir}/systemd-system/opd2413-gamemode-touch.service %{buildroot}%{_prefix}/lib/systemd/system/opd2413-gamemode-touch.service
install -D -m 0644 %{srcdir}/wayland-sessions/opd2413-gamemode.desktop %{buildroot}%{_datadir}/wayland-sessions/opd2413-gamemode.desktop
install -D -m 0644 %{srcdir}/applications/opd-gaming.desktop %{buildroot}%{_datadir}/applications/opd-gaming.desktop
install -D -m 0644 %{srcdir}/applications/opd2413-return-to-gamemode.desktop %{buildroot}%{_datadir}/applications/opd2413-return-to-gamemode.desktop
install -D -m 0644 %{srcdir}/autostart/opd2413-session-switch-clear.desktop %{buildroot}%{_sysconfdir}/xdg/autostart/opd2413-session-switch-clear.desktop
install -D -m 0644 %{srcdir}/polkit/org.opd2413.power.policy %{buildroot}%{_datadir}/polkit-1/actions/org.opd2413.power.policy
install -D -m 0644 %{srcdir}/polkit/60-opd2413-power.rules %{buildroot}%{_datadir}/polkit-1/rules.d/60-opd2413-power.rules
install -D -m 0644 %{srcdir}/polkit/org.opd2413.session.policy %{buildroot}%{_datadir}/polkit-1/actions/org.opd2413.session.policy
install -D -m 0644 %{srcdir}/polkit/60-opd2413-session-switch.rules %{buildroot}%{_datadir}/polkit-1/rules.d/60-opd2413-session-switch.rules
install -D -m 0644 %{srcdir}/sysctl/60-opd2413-gaming.conf %{buildroot}%{_prefix}/lib/sysctl.d/60-opd2413-gaming.conf
install -D -m 0644 %{srcdir}/limits/60-opd2413-gaming.conf %{buildroot}%{_sysconfdir}/security/limits.d/60-opd2413-gaming.conf
install -D -m 0644 %{srcdir}/systemd-user/60-opd2413-gaming.conf %{buildroot}%{_prefix}/lib/systemd/user.conf.d/60-opd2413-gaming.conf
install -D -m 0644 %{srcdir}/udev/60-opd2413-gaming.rules %{buildroot}%{_prefix}/lib/udev/rules.d/60-opd2413-gaming.rules
install -D -m 0644 %{srcdir}/udev/60-opd2413-xbox-hidraw.rules %{buildroot}%{_prefix}/lib/udev/rules.d/60-opd2413-xbox-hidraw.rules
install -D -m 0644 %{srcdir}/tmpfiles/60-opd2413-gaming.conf %{buildroot}%{_prefix}/lib/tmpfiles.d/60-opd2413-gaming.conf
install -D -m 0644 %{srcdir}/environment.d/61-opd2413-gaming.conf %{buildroot}%{_prefix}/lib/environment.d/61-opd2413-gaming.conf
install -D -m 0644 %{srcdir}/pipewire/pipewire-99-opd2413-gaming-buffers.conf \
    %{buildroot}%{_datadir}/pipewire/pipewire.conf.d/99-opd2413-gaming-buffers.conf
install -D -m 0644 %{srcdir}/pipewire/pipewire-pulse-99-opd2413-gaming-buffers.conf \
    %{buildroot}%{_datadir}/pipewire/pipewire-pulse.conf.d/99-opd2413-gaming-buffers.conf
install -D -m 0644 %{srcdir}/binfmt-dispatcher/50-opd2413-native-fex.toml \
    %{buildroot}%{_prefix}/lib/binfmt-dispatcher.d/50-opd2413-native-fex.toml
# Mask Asahi 16 KiB binfmt-dispatcher x86/x86_64 wrappers and early FEX entries,
# then register FEX last (zz-opd2413-*) so kernel binfmt_misc LIFO places native
# /usr/bin/FEX above qemu-x86_64-static.
mkdir -p %{buildroot}%{_sysconfdir}/binfmt.d
ln -s /dev/null %{buildroot}%{_sysconfdir}/binfmt.d/zz-binfmt-dispatcher-x86.conf
ln -s /dev/null %{buildroot}%{_sysconfdir}/binfmt.d/zz-binfmt-dispatcher-x86_64.conf
ln -s /dev/null %{buildroot}%{_sysconfdir}/binfmt.d/FEX-x86.conf
ln -s /dev/null %{buildroot}%{_sysconfdir}/binfmt.d/FEX-x86_64.conf
install -D -m 0644 %{srcdir}/binfmt/zz-opd2413-FEX-x86.conf \
    %{buildroot}%{_prefix}/lib/binfmt.d/zz-opd2413-FEX-x86.conf
install -D -m 0644 %{srcdir}/binfmt/zz-opd2413-FEX-x86_64.conf \
    %{buildroot}%{_prefix}/lib/binfmt.d/zz-opd2413-FEX-x86_64.conf
for p in throughput-performance balanced powersave; do
    install -D -m 0644 "%{srcdir}/tuned/${p}/tuned.conf" \
        "%{buildroot}%{_sysconfdir}/tuned/profiles/${p}/tuned.conf"
done

%post
/usr/lib/systemd/systemd-sysctl /usr/lib/sysctl.d/60-opd2413-gaming.conf >/dev/null 2>&1 || :
systemd-tmpfiles --create /usr/lib/tmpfiles.d/60-opd2413-gaming.conf >/dev/null 2>&1 || :
udevadm control --reload >/dev/null 2>&1 || :
udevadm trigger --subsystem-match=devfreq --action=change >/dev/null 2>&1 || :
udevadm trigger --subsystem-match=hidraw --action=change >/dev/null 2>&1 || :
for e in binfmt-dispatcher-x86 binfmt-dispatcher-x86_64 FEX-x86 FEX-x86_64; do
    if [ -e "/proc/sys/fs/binfmt_misc/${e}" ]; then
        printf '%s\n' -1 > "/proc/sys/fs/binfmt_misc/${e}" 2>/dev/null || :
    fi
done
systemctl restart systemd-binfmt.service >/dev/null 2>&1 || :
systemctl try-restart tuned.service tuned-ppd.service >/dev/null 2>&1 || :
systemctl daemon-reload >/dev/null 2>&1 || :
systemctl enable --now opd2413-gamemode-touch.socket >/dev/null 2>&1 || :
systemctl try-restart bluetooth.service >/dev/null 2>&1 || :

%preun
if [ "$1" -eq 0 ]; then
    systemctl disable --now opd2413-gamemode-touch.socket opd2413-gamemode-touch.service >/dev/null 2>&1 || :
fi

%postun
systemctl daemon-reload >/dev/null 2>&1 || :
systemctl try-restart bluetooth.service >/dev/null 2>&1 || :

%files
%{_bindir}/opd-game
%{_bindir}/opd-gaming
%{_bindir}/opd-power
%{_bindir}/steam
%{_bindir}/steamos-session-select
%dir %{_bindir}/steamos-polkit-helpers
%{_bindir}/steamos-polkit-helpers/steamos-priv-write
%dir %{_libexecdir}/opd2413
%{_libexecdir}/opd2413/opd-gamemode-bt-sync
%{_libexecdir}/opd2413/opd-gamemode-hotkeys
%{_libexecdir}/opd2413/opd-gamemode-touchd
%{_libexecdir}/opd2413/opd-gamemode-restore-power
%{_libexecdir}/opd2413/opd-gamemode-session
%{_libexecdir}/opd2413/opd-gamemode-steam
%{_libexecdir}/opd2413/opd-session-switch
%config(noreplace) %{_sysconfdir}/bluetooth/opd2413-main.conf
%dir %{_prefix}/lib/systemd/system/bluetooth.service.d
%{_prefix}/lib/systemd/system/bluetooth.service.d/90-opd2413-bluetooth.conf
%{_prefix}/lib/systemd/system/opd2413-gamemode-touch.socket
%{_prefix}/lib/systemd/system/opd2413-gamemode-touch.service
%{_datadir}/wayland-sessions/opd2413-gamemode.desktop
%{_datadir}/applications/opd-gaming.desktop
%{_datadir}/applications/opd2413-return-to-gamemode.desktop
%{_sysconfdir}/xdg/autostart/opd2413-session-switch-clear.desktop
%{_datadir}/polkit-1/actions/org.opd2413.power.policy
%{_datadir}/polkit-1/rules.d/60-opd2413-power.rules
%{_datadir}/polkit-1/actions/org.opd2413.session.policy
%{_datadir}/polkit-1/rules.d/60-opd2413-session-switch.rules
%{_prefix}/lib/sysctl.d/60-opd2413-gaming.conf
%{_sysconfdir}/security/limits.d/60-opd2413-gaming.conf
%{_prefix}/lib/systemd/user.conf.d/60-opd2413-gaming.conf
%{_prefix}/lib/udev/rules.d/60-opd2413-gaming.rules
%{_prefix}/lib/udev/rules.d/60-opd2413-xbox-hidraw.rules
%{_prefix}/lib/tmpfiles.d/60-opd2413-gaming.conf
%{_prefix}/lib/environment.d/61-opd2413-gaming.conf
%{_datadir}/pipewire/pipewire.conf.d/99-opd2413-gaming-buffers.conf
%{_datadir}/pipewire/pipewire-pulse.conf.d/99-opd2413-gaming-buffers.conf
%{_prefix}/lib/binfmt-dispatcher.d/50-opd2413-native-fex.toml
%{_prefix}/lib/binfmt.d/zz-opd2413-FEX-x86.conf
%{_prefix}/lib/binfmt.d/zz-opd2413-FEX-x86_64.conf
%{_sysconfdir}/binfmt.d/zz-binfmt-dispatcher-x86.conf
%{_sysconfdir}/binfmt.d/zz-binfmt-dispatcher-x86_64.conf
%{_sysconfdir}/binfmt.d/FEX-x86.conf
%{_sysconfdir}/binfmt.d/FEX-x86_64.conf
%dir %{_sysconfdir}/tuned/profiles/throughput-performance
%config(noreplace) %{_sysconfdir}/tuned/profiles/throughput-performance/tuned.conf
%dir %{_sysconfdir}/tuned/profiles/balanced
%config(noreplace) %{_sysconfdir}/tuned/profiles/balanced/tuned.conf
%dir %{_sysconfdir}/tuned/profiles/powersave
%config(noreplace) %{_sysconfdir}/tuned/profiles/powersave/tuned.conf
