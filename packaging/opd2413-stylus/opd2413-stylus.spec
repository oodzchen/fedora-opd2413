# rpmbuild --define 'pkgver X' --define 'pkgrel N' --define 'srcdir /repo/stylus'

Name:           opd2413-stylus
Version:        %{pkgver}
Release:        %{pkgrel}%{?dist}
Summary:        OnePlus Smart Stylus integration for Fedora on OnePlus Pad 2 Pro (OPD2413)
License:        GPL-2.0-only
BuildArch:      noarch

Requires:       kernel-opd2413
Requires:       opd2413-firmware
Requires:       bluez
Requires:       python3
Requires:       python3-gobject
Requires:       python3-pyudev
Recommends:     python3-pyside6

%description
Userspace integration for the official OnePlus Smart Stylus on the OnePlus
Pad 2 Pro (OPD2413): unifies NT36536 touchscreen and pen into one libinput
device group for touch arbitration, monitors CPS8601 inductive charger dock/
battery/mislocated events, auto-pairs and connects the stylus over BlueZ,
delivers replaceable KDE desktop notifications, and provides opd-stylus for
pressure curve, palm rejection, and sensitivity tuning.

%prep

%build

%install
install -D -m 0644 %{srcdir}/udev/81-opd2413-stylus.rules \
    %{buildroot}/usr/lib/udev/rules.d/81-opd2413-stylus.rules
install -D -m 0644 %{srcdir}/dbus/io.github.opd2413.Stylus.conf \
    %{buildroot}/usr/share/dbus-1/system.d/io.github.opd2413.Stylus.conf
install -D -m 0755 %{srcdir}/libexec/stylus-daemon \
    %{buildroot}/usr/libexec/opd2413/stylus-daemon
install -D -m 0755 %{srcdir}/libexec/stylus-notifier \
    %{buildroot}/usr/libexec/opd2413/stylus-notifier
install -D -m 0755 %{srcdir}/bin/opd-stylus \
    %{buildroot}/usr/bin/opd-stylus
install -D -m 0755 %{srcdir}/bin/opd-pen \
    %{buildroot}/usr/bin/opd-pen
ln -s opd-pen %{buildroot}/usr/bin/opd-stylus-gui
install -D -m 0644 %{srcdir}/desktop/opd-pen.desktop \
    %{buildroot}/usr/share/applications/opd-pen.desktop
install -D -m 0644 %{srcdir}/desktop/opd-pen-tray.desktop \
    %{buildroot}/etc/xdg/autostart/opd-pen-tray.desktop
for icon in %{srcdir}/icons/status/*.svg; do
    install -D -m 0644 "${icon}" \
        "%{buildroot}/usr/share/icons/hicolor/scalable/status/$(basename "${icon}")"
done

install -D -m 0644 %{srcdir}/systemd/opd2413-stylus.service \
    %{buildroot}/usr/lib/systemd/system/opd2413-stylus.service
mkdir -p %{buildroot}/usr/lib/systemd/system/multi-user.target.wants
ln -s ../opd2413-stylus.service \
    %{buildroot}/usr/lib/systemd/system/multi-user.target.wants/opd2413-stylus.service

install -D -m 0644 %{srcdir}/systemd/opd2413-stylus-notifier.service \
    %{buildroot}/usr/lib/systemd/user/opd2413-stylus-notifier.service
mkdir -p %{buildroot}/usr/lib/systemd/user/graphical-session.target.wants
ln -s ../opd2413-stylus-notifier.service \
    %{buildroot}/usr/lib/systemd/user/graphical-session.target.wants/opd2413-stylus-notifier.service

mkdir -p %{buildroot}/var/lib/opd2413/stylus

%files
/usr/lib/udev/rules.d/81-opd2413-stylus.rules
/usr/share/dbus-1/system.d/io.github.opd2413.Stylus.conf
/usr/libexec/opd2413/stylus-daemon
/usr/libexec/opd2413/stylus-notifier
/usr/bin/opd-stylus
/usr/bin/opd-pen
/usr/bin/opd-stylus-gui
/usr/share/applications/opd-pen.desktop
/etc/xdg/autostart/opd-pen-tray.desktop
/usr/share/icons/hicolor/scalable/status/opd-pen-charging-symbolic.svg
/usr/share/icons/hicolor/scalable/status/opd-pen-connected-symbolic.svg
/usr/share/icons/hicolor/scalable/status/opd-pen-disconnected-symbolic.svg
/usr/share/icons/hicolor/scalable/status/opd-pen-full-symbolic.svg
/usr/share/icons/hicolor/scalable/status/opd-pen-low-symbolic.svg
/usr/lib/systemd/system/opd2413-stylus.service
/usr/lib/systemd/system/multi-user.target.wants/opd2413-stylus.service
/usr/lib/systemd/user/opd2413-stylus-notifier.service
/usr/lib/systemd/user/graphical-session.target.wants/opd2413-stylus-notifier.service
%dir /var/lib/opd2413/stylus
