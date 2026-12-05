/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: server bindings for xdg-decoration-unstable-v1. Downstream only.
 */

namespace Xdg.Decoration {
    [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "struct zxdg_decoration_manager_v1_interface")]
    public struct ManagerInterface {
        [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "zxdg_decoration_manager_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public GetToplevelDecoration get_toplevel_decoration;
    }

    [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "struct zxdg_toplevel_decoration_v1_interface")]
    public struct ToplevelDecorationInterface {
        [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "zxdg_toplevel_decoration_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public SetMode set_mode;
        public UnsetMode unset_mode;
    }

    [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE")]
    public const uint32 MODE_CLIENT_SIDE;
    [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE")]
    public const uint32 MODE_SERVER_SIDE;
    [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "ZXDG_TOPLEVEL_DECORATION_V1_ERROR_ALREADY_CONSTRUCTED")]
    public const uint32 ERROR_ALREADY_CONSTRUCTED;

    [CCode (cheader_filename = "xdg-decoration-unstable-v1-server-protocol.h", cname = "zxdg_toplevel_decoration_v1_send_configure")]
    public static void send_configure (Wl.Resource resource, uint32 mode);

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Destroy (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void GetToplevelDecoration (Wl.Client client, Wl.Resource resource, uint32 id, Wl.Resource toplevel);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetMode (Wl.Client client, Wl.Resource resource, uint32 mode);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void UnsetMode (Wl.Client client, Wl.Resource resource);
}
