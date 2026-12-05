/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: server-side window decorations (xdg-decoration-unstable-v1). Downstream only.
 * Why: Qt, SDL and libdecor clients ask the compositor for decorations; without the protocol each
 * toolkit draws its own, so titlebars look inconsistent. Mutter derives a Wayland window's frame
 * only from the client geometry, so this needs the patched libmutter that adds
 * meta_window_set_server_frame_inset() (packages/specs/mutter).
 * Removal condition: drop if elementary/gala and mutter gain server-side decorations.
 */

namespace Gala {
    [CCode (cname = "meta_window_set_server_frame_inset", cheader_filename = "oculus-mutter-compat.h")]
    private extern void set_server_frame_inset (Meta.Window window, int left, int right, int top, int bottom);

    [CCode (cname = "oculus_wayland_surface_get_window", cheader_filename = "oculus-mutter-compat.h")]
    private extern unowned Meta.Window? wayland_surface_get_window (GLib.Object surface);

    private static Xdg.Decoration.ManagerInterface decoration_manager_interface;
    private static Xdg.Decoration.ToplevelDecorationInterface toplevel_decoration_interface;
    private static Wl.Global decoration_global;
    private static GLib.Quark decoration_quark;

    /** One xdg_toplevel_decoration_v1 object: remembers the mode and applies it to the window. */
    private class ToplevelDecoration : GLib.Object {
        public unowned Wl.Resource resource;
        private GLib.WeakRef role_ref;
        public Meta.Window? window;
        public ServerTitlebar? titlebar = null;
        public uint32 requested_mode = 0; // 0: client has no preference

        public ToplevelDecoration (Wl.Resource resource, GLib.Object role, Meta.Window? window) {
            this.resource = resource;
            this.role_ref = GLib.WeakRef (role);
            this.window = window;
        }

        /** Server side unless the client explicitly asks to draw its own. */
        public void apply () {
            var mode = requested_mode == Xdg.Decoration.MODE_CLIENT_SIDE
                ? Xdg.Decoration.MODE_CLIENT_SIDE : Xdg.Decoration.MODE_SERVER_SIDE;

            // The configure event takes effect with the next xdg_surface configure, which the inset change forces
            Xdg.Decoration.send_configure (resource, mode);

            if (window == null) {
                return;
            }

            if (mode == Xdg.Decoration.MODE_SERVER_SIDE) {
                if (titlebar == null) {
                    titlebar = new ServerTitlebar (window);
                }
                titlebar.attach ();
            } else {
                if (titlebar != null) {
                    titlebar.detach ();
                    titlebar = null;
                }
                set_server_frame_inset (window, 0, 0, 0, 0);
            }
        }

        /** The role object, or null once mutter has destroyed it. */
        public GLib.Object? get_role () {
            return role_ref.get ();
        }

        /**
         * @param reset_inset false when the client is going away: its window is being torn down, and asking
         * mutter to reconfigure it then crashes (meta_window_update_monitor on a half-destroyed window).
         */
        public void release (bool reset_inset) {
            if (titlebar != null) {
                titlebar.detach ();
                titlebar = null;
            }

            if (reset_inset && window != null) {
                set_server_frame_inset (window, 0, 0, 0, 0);
            }
        }
    }

    public void init_server_decorations (Meta.Context context) {
        unowned Wl.Display? wl_disp = get_display_from_context (context);
        if (wl_disp == null) {
            return;
        }

        decoration_manager_interface = {
            manager_destroy,
            get_toplevel_decoration,
        };

        toplevel_decoration_interface = {
            decoration_destroy,
            decoration_set_mode,
            decoration_unset_mode,
        };

        decoration_quark = GLib.Quark.from_string ("-gala-xdg-toplevel-decoration-data");

        decoration_global = Wl.Global.create (wl_disp, ref Xdg.Decoration.ManagerInterface.iface, 1, (client, version, id) => {
            unowned var resource = client.create_resource (ref Xdg.Decoration.ManagerInterface.iface, (int) version, id);
            resource.set_implementation (&decoration_manager_interface, null, (res) => {});
        });
    }

    private static void manager_destroy (Wl.Client client, Wl.Resource resource) {
        resource.destroy ();
    }

    /** The client destroyed the decoration object but keeps its window: go back to no inset. */
    private static void decoration_destroy (Wl.Client client, Wl.Resource resource) {
        var decoration = (ToplevelDecoration?) resource.get_user_data<ToplevelDecoration> ();
        if (decoration != null) {
            decoration.release (true);
        }
        resource.destroy ();
    }

    private static void unref_decoration (Wl.Resource resource) {
        var decoration = (ToplevelDecoration?) resource.get_user_data<ToplevelDecoration> ();
        if (decoration == null) {
            return;
        }

        decoration.release (false);
        var role = decoration.get_role ();
        if (role != null) {
            role.steal_qdata<ToplevelDecoration> (decoration_quark);
        }
        decoration.unref ();
    }

    private static void get_toplevel_decoration (Wl.Client client, Wl.Resource resource, uint32 id, Wl.Resource toplevel_resource) {
        // The xdg_toplevel resource's user data is mutter's role object, which knows its surface
        unowned GLib.Object? role = toplevel_resource.get_user_data<GLib.Object> ();
        if (role == null) {
            return;
        }

        if (role.get_qdata<ToplevelDecoration> (decoration_quark) != null) {
            resource.post_error (Xdg.Decoration.ERROR_ALREADY_CONSTRUCTED, "xdg_toplevel already has a decoration object");
            return;
        }

        GLib.Object? surface = null;
        role.get ("surface", out surface);
        Meta.Window? window = surface != null ? wayland_surface_get_window (surface) : null;

        unowned var decoration_resource = client.create_resource (
            ref Xdg.Decoration.ToplevelDecorationInterface.iface, resource.get_version (), id
        );
        var decoration = new ToplevelDecoration (decoration_resource, role, window);
        decoration_resource.set_implementation (&toplevel_decoration_interface, decoration.ref (), unref_decoration);
        role.set_qdata (decoration_quark, decoration);

        decoration.apply ();
    }

    private static void decoration_set_mode (Wl.Client client, Wl.Resource resource, uint32 mode) {
        var decoration = (ToplevelDecoration?) resource.get_user_data<ToplevelDecoration> ();
        if (decoration != null) {
            decoration.requested_mode = mode;
            decoration.apply ();
        }
    }

    private static void decoration_unset_mode (Wl.Client client, Wl.Resource resource) {
        var decoration = (ToplevelDecoration?) resource.get_user_data<ToplevelDecoration> ();
        if (decoration != null) {
            decoration.requested_mode = 0;
            decoration.apply ();
        }
    }
}
