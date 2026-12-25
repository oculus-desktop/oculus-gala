/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Stands in for gala-daemon on the private session bus, and records what the shell asks of it. */
[DBus (name = "com.oculusdesktop.gala.daemon")]
public class Gala.FakeDaemon : Object {
    [DBus (visible = false)]
    public int window_menus = 0;
    [DBus (visible = false)]
    public int desktop_menus = 0;
    [DBus (visible = false)]
    public int x = 0;
    [DBus (visible = false)]
    public int y = 0;

    private uint owner_id = 0;
    private uint registration_id = 0;
    private DBusConnection? bus = null;

    public async void show_window_menu (int width, int height, int x, int y) throws Error {
        window_menus++;
        this.x = x;
        this.y = y;
    }

    public async void show_desktop_menu (int display_width, int display_height, int x, int y) throws Error {
        desktop_menus++;
    }

    [DBus (visible = false)]
    public void own () {
        owner_id = Bus.own_name (BusType.SESSION, "com.oculusdesktop.gala.daemon", NONE, (connection) => {
            bus = connection;
            try {
                registration_id = connection.register_object ("/com/oculusdesktop/gala/daemon", this);
            } catch (Error e) {
                error (e.message);
            }
        });
    }

    [DBus (visible = false)]
    public void unown () {
        bus.unregister_object (registration_id);
        Bus.unown_name (owner_id);
    }
}

/** The notification server, which the shell sends its own notifications to. */
[DBus (name = "org.freedesktop.Notifications")]
public class Gala.FakeNotifications : Object {
    public signal void action_invoked (uint32 id, string action_key);
    public signal void notification_closed (uint32 id, uint32 reason);

    [DBus (visible = false)]
    public int sent = 0;
    [DBus (visible = false)]
    public string last_summary = "";
    [DBus (visible = false)]
    public string last_body = "";
    [DBus (visible = false)]
    public string[] last_actions = {};

    public uint32 notify (string app_name, uint32 replaces_id, string app_icon, string summary,
        string body, string[] actions, HashTable<string, Variant> hints, int32 expire_timeout) throws Error {
        sent++;
        last_summary = summary;
        last_body = body;
        last_actions = actions;
        return sent;
    }
}
