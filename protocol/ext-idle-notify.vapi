/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: server bindings for ext-idle-notify-v1.
 */

namespace Ext.IdleNotify {
    [CCode (cheader_filename = "ext-idle-notify-v1-server-protocol.h", cname = "struct ext_idle_notifier_v1_interface")]
    public struct NotifierInterface {
        [CCode (cheader_filename = "ext-idle-notify-v1-server-protocol.h", cname = "ext_idle_notifier_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
        public GetNotification get_idle_notification;
        public GetNotification get_input_idle_notification;
    }

    [CCode (cheader_filename = "ext-idle-notify-v1-server-protocol.h", cname = "struct ext_idle_notification_v1_interface")]
    public struct NotificationInterface {
        [CCode (cheader_filename = "ext-idle-notify-v1-server-protocol.h", cname = "ext_idle_notification_v1_interface")]
        public static Wl.Interface iface;
        public Destroy destroy;
    }

    [CCode (cheader_filename = "ext-idle-notify-v1-server-protocol.h", cname = "ext_idle_notification_v1_send_idled")]
    public static void send_idled (Wl.Resource resource);
    [CCode (cheader_filename = "ext-idle-notify-v1-server-protocol.h", cname = "ext_idle_notification_v1_send_resumed")]
    public static void send_resumed (Wl.Resource resource);

    [CCode (has_target = false, has_typedef = false)]
    public delegate void Destroy (Wl.Client client, Wl.Resource resource);
    [CCode (has_target = false, has_typedef = false)]
    public delegate void GetNotification (Wl.Client client, Wl.Resource resource, uint32 id, uint32 timeout, Wl.Resource seat);
}
