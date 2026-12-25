/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: server bindings for oculus-desktop-shell-v1. Downstream only.
 */

namespace Oculus.DesktopShell {
    [CCode (cheader_filename = "oculus-desktop-shell-v1-server-protocol.h", cname = "struct oculus_desktop_shell_v1_interface")]
    public struct ShellInterface {
        [CCode (cheader_filename = "oculus-desktop-shell-v1-server-protocol.h", cname = "oculus_desktop_shell_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public Removed removed_make_desktop;
        public SetLauncherKey set_launcher_key;
        public GetSurfaceExtras get_surface_extras;
    }

    [CCode (cheader_filename = "oculus-desktop-shell-v1-server-protocol.h", cname = "struct oculus_surface_extras_v1_interface")]
    public struct SurfaceExtrasInterface {
        [CCode (cheader_filename = "oculus-desktop-shell-v1-server-protocol.h", cname = "oculus_surface_extras_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public SetHideMode set_hide_mode;
        public RequestVisibleInMultitaskingView request_visible_in_multitasking_view;
        public SetContentInsets set_content_insets;
        public SurfaceExtrasMakeDesktop make_desktop;
        public AddBlur add_blur;
        public RemoveBlur remove_blur;
    }

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Destroy (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void Removed (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetLauncherKey (Wl.Client client, Wl.Resource resource, uint32 enabled);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void GetSurfaceExtras (Wl.Client client, Wl.Resource resource, uint32 id, Wl.Resource surface);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetHideMode (Wl.Client client, Wl.Resource resource, uint32 hide_mode);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void RequestVisibleInMultitaskingView (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetContentInsets (Wl.Client client, Wl.Resource resource, uint32 left, uint32 right, uint32 top, uint32 bottom);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SurfaceExtrasMakeDesktop (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void AddBlur (Wl.Client client, Wl.Resource resource, uint32 left, uint32 right, uint32 top, uint32 bottom, uint32 clip_radius);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void RemoveBlur (Wl.Client client, Wl.Resource resource);

    [CCode (cheader_filename = "oculus-desktop-shell-v1-server-protocol.h", cname = "struct oculus_panel_attach_v1_interface")]
    public struct PanelAttachInterface {
        [CCode (cheader_filename = "oculus-desktop-shell-v1-server-protocol.h", cname = "oculus_panel_attach_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public Attach attach;
    }

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Attach (Wl.Client client, Wl.Resource resource, Wl.Resource surface);
}
