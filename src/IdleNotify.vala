/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 *
 * ext-idle-notify-v1: tells a client when the user has been idle for a time it chose, and when they are back.
 * Mutter keeps the idle time of the seat, so this only passes its watches on. Idle inhibitors
 * (idle-inhibit-unstable-v1) are not looked at: mutter does not make them known outside the session's idle
 * handling, so a client that is notified of idling is also notified while a video plays.
 */

namespace Gala {
    // mutter's idle monitor header needs the macros of meta/window.h, which the compat header brings in first
    [CCode (cname = "meta_window_get_layer_shell_info", cheader_filename = "oculus-mutter-compat.h")]
    private extern bool idle_notify_header_order (
        Meta.Window window, out uint layer, out uint anchor, out int exclusive_zone,
        out uint exclusive_edge, out uint keyboard_interactivity
    );

    private static Ext.IdleNotify.NotifierInterface idle_notifier_interface;
    private static Ext.IdleNotify.NotificationInterface idle_notification_interface;
    private static Wl.Global idle_notifier_global;
    private static Meta.IdleMonitor? idle_monitor;

    /** One ext_idle_notification_v1 object. */
    private class IdleNotification : GLib.Object {
        private unowned Wl.Resource resource;
        private uint idle_watch_id = 0;
        private uint active_watch_id = 0;

        public IdleNotification (Wl.Resource resource, uint timeout_msec) {
            this.resource = resource;

            // The watch stays and fires again every time the user has been idle that long
            idle_watch_id = idle_monitor.add_idle_watch (timeout_msec, on_idle);

            // A client that asks while the user is already idle is told at once
            if (idle_monitor.get_idletime () >= timeout_msec) {
                on_idle (idle_monitor, idle_watch_id);
            }
        }

        private void on_idle (Meta.IdleMonitor monitor, uint watch_id) {
            if (active_watch_id != 0) {
                return;
            }

            Ext.IdleNotify.send_idled (resource);
            active_watch_id = idle_monitor.add_user_active_watch (on_active);
        }

        private void on_active (Meta.IdleMonitor monitor, uint watch_id) {
            active_watch_id = 0;
            Ext.IdleNotify.send_resumed (resource);
        }

        public void release () {
            if (idle_watch_id != 0) {
                idle_monitor.remove_watch (idle_watch_id);
                idle_watch_id = 0;
            }

            if (active_watch_id != 0) {
                idle_monitor.remove_watch (active_watch_id);
                active_watch_id = 0;
            }
        }
    }

    public void init_idle_notify (Meta.Context context) {
        unowned Wl.Display? wl_disp = get_display_from_context (context);
        if (wl_disp == null) {
            return;
        }

        idle_monitor = context.get_backend ().get_core_idle_monitor ();

        idle_notifier_interface = {
            idle_notifier_destroy,
            get_idle_notification,
            get_idle_notification, // get_input_idle_notification: inhibitors are not looked at, so it is the same
        };

        idle_notification_interface = {
            idle_notifier_destroy,
        };

        idle_notifier_global = Wl.Global.create (wl_disp, ref Ext.IdleNotify.NotifierInterface.iface, 2, (client, version, id) => {
            unowned var resource = client.create_resource (ref Ext.IdleNotify.NotifierInterface.iface, (int) version, id);
            resource.set_implementation (&idle_notifier_interface, null, (res) => {});
        });
    }

    private static void idle_notifier_destroy (Wl.Client client, Wl.Resource resource) {
        resource.destroy ();
    }

    private static void idle_notification_released (Wl.Resource resource) {
        var notification = resource.get_user_data<IdleNotification> ();
        notification.release ();
        notification.unref ();
    }

    private static void get_idle_notification (Wl.Client client, Wl.Resource resource, uint32 id, uint32 timeout, Wl.Resource seat) {
        unowned var notification_resource = client.create_resource (ref Ext.IdleNotify.NotificationInterface.iface, resource.get_version (), id);
        var notification = new IdleNotification (notification_resource, timeout);
        notification_resource.set_implementation (&idle_notification_interface, notification.ref (), idle_notification_released);
    }
}
