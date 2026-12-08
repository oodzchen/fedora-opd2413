# rpmbuild --define 'pkgver X' --define 'pkgrel N' --define 'srcdir /repo/device/audio'

Name:           opd2413-audio
Version:        %{pkgver}
Release:        %{pkgrel}
Summary:        ALSA UCM profile and AudioReach topology for the OnePlus Pad 2 Pro
License:        BSD-3-Clause
BuildArch:      noarch

Requires:       alsa-ucm
Requires:       opd2413-firmware

%description
UCM configuration for the OnePlus-Pad-2-Pro sound card (six AW88261
amplifiers over TDM, WCD939x capture), the AudioReach topology it loads,
and Android-style Bluetooth headset/earbud connect/disconnect WirePlumber
audio routing and anti-leak policy.

%prep

%build

%install
mkdir -p %{buildroot}/usr/share/alsa/ucm2
cp -r %{srcdir}/ucm2/. %{buildroot}/usr/share/alsa/ucm2/
install -D -m 0644 %{srcdir}/topology/OnePlus-Pad-2-Pro-tplg.bin %{buildroot}/usr/lib/firmware/qcom/sm8750/OnePlus-Pad-2-Pro-tplg.bin
install -D -m 0644 %{srcdir}/wireplumber/60-opd2413-bt-audio.conf %{buildroot}%{_datadir}/wireplumber/wireplumber.conf.d/60-opd2413-bt-audio.conf
install -D -m 0644 %{srcdir}/wireplumber/opd2413-bt-policy-core.lua %{buildroot}%{_datadir}/wireplumber/scripts/lib/opd2413-bt-policy-core.lua
install -D -m 0644 %{srcdir}/wireplumber/bt-audio-policy.lua %{buildroot}%{_datadir}/wireplumber/scripts/opd2413/bt-audio-policy.lua

%files
/usr/share/alsa/ucm2/conf.d/sm8750/sm8750.conf
/usr/share/alsa/ucm2/conf.d/sm8750/OnePlus-Pad-2-Pro.conf
/usr/share/alsa/ucm2/Qualcomm/sm8750/OnePlus-Pad-2-Pro
/usr/lib/firmware/qcom/sm8750/OnePlus-Pad-2-Pro-tplg.bin
%{_datadir}/wireplumber/wireplumber.conf.d/60-opd2413-bt-audio.conf
%{_datadir}/wireplumber/scripts/lib/opd2413-bt-policy-core.lua
%dir %{_datadir}/wireplumber/scripts/opd2413
%{_datadir}/wireplumber/scripts/opd2413/bt-audio-policy.lua
