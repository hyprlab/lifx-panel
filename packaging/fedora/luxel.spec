%global appid co.hyprlab.Luxel
# Built by tools/build-packages.sh, which passes the version from Cargo.toml
# (--define pkg_version). The payload is a binary built outside rpmbuild,
# stripped by the release profile, so there is no debug info to extract.
%global debug_package %{nil}

Name:           luxel
Version:        %{pkg_version}
Release:        1%{?dist}
Summary:        Control LIFX smart bulbs and SmartLife devices from the desktop
License:        AGPL-3.0-or-later
URL:            https://luxel.hyprlab.co
Source0:        %{name}-%{version}-bin.tar

%description
Luxel discovers LIFX smart bulbs on the local network and switches them on
and off, dims them, sets white temperature and color, and saves scenes. It
also controls SmartLife (Tuya) plugs over their local protocol. Rooms and
scenes are stored on this machine; a LIFX Cloud token is optional.

%prep
%setup -q -n %{name}-%{version}-bin

%install
install -Dm755 luxel %{buildroot}%{_bindir}/luxel
# The dnf repository on luxel.hyprlab.co, the same file the site serves at
# /rpm/luxel.repo: an RPM installed from a download then updates with the rest
# of the system. noreplace keeps a user's own edits (enabled=0) on upgrade.
install -Dm644 luxel.repo %{buildroot}%{_sysconfdir}/yum.repos.d/luxel.repo
install -Dm644 %{appid}.desktop %{buildroot}%{_datadir}/applications/%{appid}.desktop
install -Dm644 %{appid}.metainfo.xml %{buildroot}%{_datadir}/metainfo/%{appid}.metainfo.xml
install -d %{buildroot}%{_datadir}/icons
cp -r hicolor %{buildroot}%{_datadir}/icons/

%files
%license LICENSE
%{_bindir}/luxel
%config(noreplace) %{_sysconfdir}/yum.repos.d/luxel.repo
%{_datadir}/applications/%{appid}.desktop
%{_datadir}/metainfo/%{appid}.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/%{appid}.png
%{_datadir}/icons/hicolor/scalable/apps/%{appid}.svg
%{_datadir}/icons/hicolor/symbolic/apps/%{appid}-symbolic.svg

%changelog
* Fri Dec 04 2026 Hyprlab <hyprlab@proton.me> - 2.0.1-1
- First RPM package
