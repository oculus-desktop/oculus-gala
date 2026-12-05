/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/gaming): not for elementary upstream.
 * Removal condition: elementary ships its own game-mode handling in Gala.
 */

[DBus (name = "com.feralinteractive.GameMode")]
private interface Gala.GameModeDaemon : Object {
    public abstract int client_count { owned get; }
}

[DBus (name = "org.gnome.SessionManager")]
private interface Gala.SessionManagerInhibit : Object {
    public abstract uint32 inhibit (string app_id, uint32 toplevel_xid, string reason, uint32 flags) throws Error;
    public abstract void uninhibit (uint32 cookie) throws Error;
}

/**
 * Tracks Feral GameMode. While at least one game is registered, `active` is true; Gala uses that
 * to drop animations and background blur and to keep the screen from dimming or locking.
 * User settings are never changed: everything is restored when the last game exits.
 */
public class Gala.GameMode : Object {
    private const uint32 INHIBIT_IDLE = 8;
    private const string BUS_NAME = "com.feralinteractive.GameMode";

    private static GameMode? instance = null;

    public static unowned GameMode get_default () {
        if (instance == null) {
            instance = new GameMode ();
        }
        return instance;
    }

    public bool active { get; private set; default = false; }

    private GameModeDaemon? daemon = null;
    private uint32 inhibit_cookie = 0;

    private GameMode () {
        Bus.watch_name (BusType.SESSION, BUS_NAME, BusNameWatcherFlags.NONE, on_appeared, on_vanished);
    }

    private void on_appeared (DBusConnection connection, string name, string owner) {
        try {
            daemon = connection.get_proxy_sync (name, "/com/feralinteractive/GameMode", DBusProxyFlags.NONE);
            ((DBusProxy) daemon).g_properties_changed.connect (update);
            update ();
        } catch (Error e) {
            warning ("Could not connect to GameMode: %s", e.message);
        }
    }

    private void on_vanished (DBusConnection connection, string name) {
        daemon = null;
        update ();
    }

    private void update () {
        var should_be_active = daemon != null && daemon.client_count > 0;
        if (should_be_active == active) {
            return;
        }

        active = should_be_active;
        sync_idle_inhibit ();
    }

    private void sync_idle_inhibit () {
        try {
            if (active && inhibit_cookie == 0) {
                SessionManagerInhibit session = Bus.get_proxy_sync (
                    BusType.SESSION, "org.gnome.SessionManager", "/org/gnome/SessionManager"
                );
                inhibit_cookie = session.inhibit ("com.oculusdesktop.gala", 0, "Game Mode is active", INHIBIT_IDLE);
            } else if (!active && inhibit_cookie != 0) {
                SessionManagerInhibit session = Bus.get_proxy_sync (
                    BusType.SESSION, "org.gnome.SessionManager", "/org/gnome/SessionManager"
                );
                session.uninhibit (inhibit_cookie);
                inhibit_cookie = 0;
            }
        } catch (Error e) {
            warning ("Could not change the idle inhibitor for Game Mode: %s", e.message);
        }
    }
}
