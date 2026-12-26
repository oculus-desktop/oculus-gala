/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: server bindings for oculus-contrast-v1. Downstream only.
 */

namespace Oculus.Contrast {
    [CCode (cheader_filename = "oculus-contrast-v1-server-protocol.h", cname = "struct oculus_contrast_v1_interface")]
    public struct ManagerInterface {
        [CCode (cheader_filename = "oculus-contrast-v1-server-protocol.h", cname = "oculus_contrast_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public GetRegion get_region;
    }

    [CCode (cheader_filename = "oculus-contrast-v1-server-protocol.h", cname = "struct oculus_contrast_region_v1_interface")]
    public struct RegionInterface {
        [CCode (cheader_filename = "oculus-contrast-v1-server-protocol.h", cname = "oculus_contrast_region_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public SetRegion set_region;
        public SetGlass set_glass;
    }

    [CCode (cheader_filename = "oculus-contrast-v1-server-protocol.h", cname = "oculus_contrast_region_v1_send_foreground")]
    public static void send_foreground (Wl.Resource resource, uint32 foreground);

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Destroy (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void GetRegion (Wl.Client client, Wl.Resource resource, uint32 id, Wl.Resource surface);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetRegion (Wl.Client client, Wl.Resource resource, int x, int y, int width, int height);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetGlass (Wl.Client client, Wl.Resource resource, uint32 red, uint32 green, uint32 blue, uint32 alpha);
}
