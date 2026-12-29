
Name:           oculus-gala
Version:        27.0
Release:        %autorelease -b 54
Summary:        Window manager and compositor of Oculus Desktop
License:        GPL-3.0-or-later AND LGPL-3.0-or-later AND LGPL-2.1-or-later AND LGPL-2.0-or-later
URL:            https://github.com/oculus-desktop/oculus-gala
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  xorg-x11-server-Xvfb
BuildRequires:  dbus-daemon
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  sassc
BuildRequires:  git
BuildRequires:  pkgconfig(atk-bridge-2.0)
BuildRequires:  pkgconfig(gee-0.8)
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(gio-unix-2.0)
BuildRequires:  pkgconfig(glib-2.0) >= 2.91
Requires:       glib2 >= 2.91
BuildRequires:  pkgconfig(glycin-2)
BuildRequires:  pkgconfig(gmodule-2.0)
BuildRequires:  pkgconfig(gnome-bg-4)
BuildRequires:  pkgconfig(gnome-desktop-4)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(granite-9)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(ibus-1.0)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(libmutter-51)
BuildRequires:  pkgconfig(libmutter-test-51)
BuildRequires:  pkgconfig(libsystemd)
BuildRequires:  pkgconfig(mutter-clutter-51)
BuildRequires:  pkgconfig(mutter-cogl-51)
BuildRequires:  pkgconfig(mutter-mtk-51)
BuildRequires:  pkgconfig(sqlite3)
BuildRequires:  pkgconfig(systemd)
BuildRequires:  pkgconfig(wayland-scanner)
BuildRequires:  pkgconfig(wayland-server)
BuildRequires:  pkgconfig(libmutter-51)
BuildRequires:  pkgconfig(mutter-mtk-51)
BuildRequires:  pkgconfig(mutter-cogl-51)
BuildRequires:  pkgconfig(mutter-clutter-51)

# server-side decorations call meta_window_set_server_frame_inset(), added by our patched mutter (specs/oculus-mutter)
# wlr-layer-shell: LayerShellWindow calls meta_window_get_layer_shell_info(), added in 51.2-1.oculus5
# Super+D hides games that leave the minimize function out of their hints: meta_window_minimize_forced(), added in 51.2-1.oculus6
Requires:       mutter >= 51.2-1.oculus6

BuildRequires:  systemd-rpm-macros

%description
The window manager and compositor: windows, workspaces, animations, keyboard
shortcuts and the panel's place on the screen.

It originated at elementary OS (https://github.com/elementary/gala) and is now
maintained by Oculus Desktop.

%package devel
Summary:        Development files for %{name}
Requires:       %{name}%{?_isa} = %{version}-%{release}

%description devel
Headers, bindings and pkg-config file of %{name}.

%prep
%autosetup

%build
%meson 
%meson_build

%install
%meson_install
%find_lang gala

%check
# as the repositories' CI runs them: a virtual X display, no accessibility bus, software rendering
export LANG=C.UTF-8 NO_AT_BRIDGE=1 GTK_A11Y=none GSK_RENDERER=cairo GSETTINGS_BACKEND=memory GDK_BACKEND=x11
export XDG_RUNTIME_DIR="$(mktemp -d)"
xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- meson test -C %{_vpath_builddir} --print-errorlogs --timeout-multiplier 3

%post
%systemd_user_post com.oculusdesktop.gala.service

%preun
%systemd_user_preun com.oculusdesktop.gala.service

%postun
%systemd_user_postun com.oculusdesktop.gala.service

%files -f gala.lang
%license COPYING
%config(noreplace) %{_sysconfdir}/xdg/io.elementary.desktop.wm.shell
%{_bindir}/gala
%{_bindir}/gala-daemon
%{_userunitdir}/com.oculusdesktop.gala.service
%{_libdir}/gala/
%{_libdir}/libgala.so.0
%{_libdir}/libgala.so.0.0.0
%{_datadir}/applications/gala-multitaskingview.desktop
%{_datadir}/applications/gala-other.desktop
%{_datadir}/applications/gala-wayland.desktop
%{_datadir}/applications/gala.desktop
%{_datadir}/glib-2.0/schemas/20_elementary.pantheon.wm.gschema.override
%{_datadir}/glib-2.0/schemas/org.pantheon.desktop.gala.gschema.xml
%{_metainfodir}/gala.metainfo.xml
%{_datadir}/oculus-desktop/

%files devel
%{_includedir}/gala/
%{_libdir}/libgala.so
%{_libdir}/pkgconfig/gala.pc
%{_datadir}/vala/vapi/gala.deps
%{_datadir}/vala/vapi/gala.vapi

%changelog
%autochangelog
