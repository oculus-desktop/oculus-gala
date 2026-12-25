/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: oculus-desktop-shell-v1, the shell behavior that wlr-layer-shell does not cover. Downstream only.
 */

namespace Gala {
    private static Oculus.DesktopShell.ShellInterface desktop_shell_interface;
    private static Oculus.DesktopShell.SurfaceExtrasInterface surface_extras_interface;
    private static Wl.Global desktop_shell_global;
    private static Oculus.DesktopShell.PanelAttachInterface panel_attach_interface;
    private static Wl.Global panel_attach_global;

    public void init_desktop_shell (Meta.Context context) {
        unowned Wl.Display? wl_disp = get_display_from_context (context);
        if (wl_disp == null) {
            return;
        }

        desktop_shell_interface = {
            desktop_shell_destroy,
            desktop_shell_removed_request,
            desktop_shell_set_launcher_key,
            desktop_shell_get_surface_extras,
        };

        surface_extras_interface = {
            desktop_shell_destroy,
            surface_extras_set_hide_mode,
            surface_extras_request_visible_in_multitasking_view,
            surface_extras_set_content_insets,
            surface_extras_make_desktop,
            surface_extras_add_blur,
            surface_extras_remove_blur,
        };

        desktop_shell_global = Wl.Global.create (wl_disp, ref Oculus.DesktopShell.ShellInterface.iface, 2, (client, version, id) => {
            unowned var resource = client.create_resource (ref Oculus.DesktopShell.ShellInterface.iface, (int) version, id);
            resource.set_implementation (&desktop_shell_interface, null, (res) => {});
        });

        init_panel_attach (wl_disp);
    }

    private static void init_panel_attach (Wl.Display wl_disp) {
        panel_attach_interface = {
            desktop_shell_destroy,
            panel_attach_attach,
        };

        panel_attach_global = Wl.Global.create (wl_disp, ref Oculus.DesktopShell.PanelAttachInterface.iface, 1, (client, version, id) => {
            unowned var resource = client.create_resource (ref Oculus.DesktopShell.PanelAttachInterface.iface, (int) version, id);
            resource.set_implementation (&panel_attach_interface, null, (res) => {});
        });
    }

    private static void panel_attach_attach (Wl.Client client, Wl.Resource resource, Wl.Resource surface_resource) {
        unowned GLib.Object? wayland_surface = surface_resource.get_user_data<GLib.Object> ();
        var window = new SurfaceExtras (wayland_surface).get_window ();
        if (window == null) {
            warning ("Surface tried to attach to the panel but has no window.");
            return;
        }

        ShellClientsManager.get_instance ().attach_to_panel (window);
    }

    private static void desktop_shell_destroy (Wl.Client client, Wl.Resource resource) {
        resource.destroy ();
    }

    /** make_desktop was removed. Its slot stays so that the opcodes after it do not change. */
    private static void desktop_shell_removed_request (Wl.Client client, Wl.Resource resource) {
        resource.post_error (
            Wl.DisplayError.INVALID_METHOD,
            "oculus_desktop_shell_v1: make_desktop was removed, use wlr-layer-shell and oculus_surface_extras_v1.make_desktop"
        );
    }

    private static void desktop_shell_set_launcher_key (Wl.Client client, Wl.Resource resource, uint32 enabled) {
        ShellClientsManager.get_instance ().launcher_key_shows_desktop = enabled == 1;
    }

    /** Holds the surface of an oculus_surface_extras_v1 object, which the client may outlive. */
    private class SurfaceExtras : GLib.Object {
        private GLib.WeakRef wayland_surface;

        public SurfaceExtras (GLib.Object wayland_surface) {
            this.wayland_surface = GLib.WeakRef (wayland_surface);
        }

        public Meta.Window? get_window () {
            var surface = wayland_surface.get ();
            if (surface == null) {
                return null;
            }

            Meta.Window? window = null;
            surface.get ("window", out window, null);
            return window;
        }
    }

    private static void surface_extras_destroyed (Wl.Resource resource) {
        resource.get_user_data<GLib.Object> ().unref ();
    }

    private static void desktop_shell_get_surface_extras (Wl.Client client, Wl.Resource resource, uint32 id, Wl.Resource surface_resource) {
        unowned GLib.Object? wayland_surface = surface_resource.get_user_data<GLib.Object> ();

        var extras = new SurfaceExtras (wayland_surface);
        unowned var extras_resource = client.create_resource (ref Oculus.DesktopShell.SurfaceExtrasInterface.iface, resource.get_version (), id);
        extras_resource.set_implementation (&surface_extras_interface, extras.ref (), surface_extras_destroyed);
    }

    private static void surface_extras_set_hide_mode (Wl.Client client, Wl.Resource resource, uint32 hide_mode) {
        if (hide_mode > PanelHideMode.ALWAYS) {
            resource.post_error (Wl.DisplayError.INVALID_OBJECT, "invalid hide mode %u", hide_mode);
            return;
        }

        var window = resource.get_user_data<SurfaceExtras> ().get_window ();
        if (window == null) {
            warning ("Surface tried to set a hide mode but has no window.");
            return;
        }

        ShellClientsManager.get_instance ().set_layer_hide_mode (window, (PanelHideMode) hide_mode);
    }

    private static void surface_extras_request_visible_in_multitasking_view (Wl.Client client, Wl.Resource resource) {
        var window = resource.get_user_data<SurfaceExtras> ().get_window ();
        if (window == null) {
            warning ("Surface tried to be visible in the multitasking view but has no window.");
            return;
        }

        ShellClientsManager.get_instance ().request_layer_visible_in_multitasking_view (window);
    }

    private static void surface_extras_set_content_insets (Wl.Client client, Wl.Resource resource, uint32 left, uint32 right, uint32 top, uint32 bottom) {
        var window = resource.get_user_data<SurfaceExtras> ().get_window ();
        if (window == null) {
            warning ("Surface tried to set content insets but has no window.");
            return;
        }

        ShellClientsManager.get_instance ().set_layer_content_insets (window, (int) left, (int) right, (int) top, (int) bottom);
    }

    private static void surface_extras_make_desktop (Wl.Client client, Wl.Resource resource) {
        var window = resource.get_user_data<SurfaceExtras> ().get_window ();
        if (window == null) {
            warning ("Surface tried to be the desktop but has no window.");
            return;
        }

        ShellClientsManager.get_instance ().make_layer_desktop (window);
    }

    private static void surface_extras_add_blur (Wl.Client client, Wl.Resource resource, uint32 left, uint32 right, uint32 top, uint32 bottom, uint32 clip_radius) {
        var window = resource.get_user_data<SurfaceExtras> ().get_window ();
        if (window == null) {
            warning ("Surface tried to set a blur but has no window.");
            return;
        }

        BlurManager.get_instance ().add_blur (window, left, right, top, bottom, clip_radius);
    }

    private static void surface_extras_remove_blur (Wl.Client client, Wl.Resource resource) {
        var window = resource.get_user_data<SurfaceExtras> ().get_window ();
        if (window == null) {
            return;
        }

        BlurManager.get_instance ().remove_blur (window);
    }
}
