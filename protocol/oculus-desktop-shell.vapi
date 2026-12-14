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
        public MakeDesktop make_desktop;
        public SetLauncherKey set_launcher_key;
    }

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Destroy (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void MakeDesktop (Wl.Client client, Wl.Resource resource, Wl.Resource surface, string connector);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetLauncherKey (Wl.Client client, Wl.Resource resource, uint32 enabled);
}
