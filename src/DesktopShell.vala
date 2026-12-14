/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: oculus-desktop-shell-v1, which lets the launcher draw on the desktop. Downstream only.
 */

namespace Gala {
    private static Oculus.DesktopShell.ShellInterface desktop_shell_interface;
    private static Wl.Global desktop_shell_global;

    public void init_desktop_shell (Meta.Context context) {
        unowned Wl.Display? wl_disp = get_display_from_context (context);
        if (wl_disp == null) {
            return;
        }

        desktop_shell_interface = {
            desktop_shell_destroy,
            desktop_shell_make_desktop,
            desktop_shell_set_launcher_key,
        };

        desktop_shell_global = Wl.Global.create (wl_disp, ref Oculus.DesktopShell.ShellInterface.iface, 1, (client, version, id) => {
            unowned var resource = client.create_resource (ref Oculus.DesktopShell.ShellInterface.iface, (int) version, id);
            resource.set_implementation (&desktop_shell_interface, null, (res) => {});
        });
    }

    private static void desktop_shell_destroy (Wl.Client client, Wl.Resource resource) {
        resource.destroy ();
    }

    private static void desktop_shell_make_desktop (Wl.Client client, Wl.Resource resource, Wl.Resource surface_resource, string connector) {
        unowned GLib.Object? wayland_surface = surface_resource.get_user_data<GLib.Object> ();

        Meta.Window? window = null;
        wayland_surface.get ("window", out window, null);
        if (window == null) {
            warning ("make_desktop: the surface has no window yet.");
            return;
        }

        ShellClientsManager.get_instance ().make_desktop (window, connector);
    }

    private static void desktop_shell_set_launcher_key (Wl.Client client, Wl.Resource resource, uint32 enabled) {
        ShellClientsManager.get_instance ().launcher_key_shows_desktop = enabled == 1;
    }
}
