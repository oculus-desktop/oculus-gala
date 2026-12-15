/*
 * Copyright 2023-2026 elementary, Inc. <https://elementary.io>
 * Copyright 2023 Corentin Noël <tintou@noel.tf>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Pantheon.Desktop {
    [CCode (cheader_filename = "pantheon-desktop-shell-server-protocol.h", cname = "struct io_elementary_pantheon_shell_v1_interface")]
    public struct ShellInterface {
        [CCode (cheader_filename = "pantheon-desktop-shell-server-protocol.h", cname = "io_elementary_pantheon_shell_v1_interface")]
        public static Wl.Interface iface;
        public Pantheon.Desktop.Removed removed_get_panel;
        public Pantheon.Desktop.Removed removed_get_widget;
        public Pantheon.Desktop.GetExtendedBehavior get_extended_behavior;
        public Pantheon.Desktop.GetGreeter get_greeter;
    }

    [CCode (cheader_filename = "pantheon-desktop-shell-server-protocol.h", cname = "struct io_elementary_pantheon_extended_behavior_v1_interface")]
    public struct ExtendedBehaviorInterface {
        [CCode (cheader_filename = "pantheon-desktop-shell-server-protocol.h", cname = "io_elementary_pantheon_extended_behavior_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public SetKeepAbove set_keep_above;
        public MakeCentered make_centered;
        public Focus focus;
        public MakeModal make_modal;
        public MakeMonitorLabel make_monitor_label;
    }

    [CCode (cheader_filename = "pantheon-desktop-shell-server-protocol.h", cname = "struct io_elementary_pantheon_greeter_v1_interface")]
    public struct GreeterInterface {
        [CCode (cheader_filename = "pantheon-desktop-shell-server-protocol.h", cname = "io_elementary_pantheon_greeter_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public MakeGreeter make_greeter;
    }

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Removed (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void GetExtendedBehavior (Wl.Client client, Wl.Resource resource, uint32 output, Wl.Resource surface);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void GetGreeter (Wl.Client client, Wl.Resource resource, uint32 output, Wl.Resource surface);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void Focus (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void SetKeepAbove (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void MakeCentered (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void MakeModal (Wl.Client client, Wl.Resource resource, uint dim);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void MakeMonitorLabel (Wl.Client client, Wl.Resource resource, int monitor_index);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void MakeGreeter (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void Destroy (Wl.Client client, Wl.Resource resource);
}
