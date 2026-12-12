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

    /** Emitted when the set of registered games (their process ids) changes. */
    public signal void games_changed ();

    private Gee.HashSet<int> game_pids = new Gee.HashSet<int> ();

    private GameModeDaemon? daemon = null;
    private uint32 inhibit_cookie = 0;

    private GameMode () {
        Bus.watch_name (BusType.SESSION, BUS_NAME, BusNameWatcherFlags.NONE, on_appeared, on_vanished);
    }

    private void on_appeared (DBusConnection connection, string name, string owner) {
        try {
            daemon = connection.get_proxy_sync (name, "/com/feralinteractive/GameMode", DBusProxyFlags.NONE);
            ((DBusProxy) daemon).g_properties_changed.connect (update);
            connection.signal_subscribe (name, "com.feralinteractive.GameMode", null, "/com/feralinteractive/GameMode",
                null, DBusSignalFlags.NONE, () => refresh_games.begin (connection));
            update ();
            refresh_games.begin (connection);
        } catch (Error e) {
            warning ("Could not connect to GameMode: %s", e.message);
        }
    }

    private void on_vanished (DBusConnection connection, string name) {
        daemon = null;
        update ();
        set_games ({});
    }

    private async void refresh_games (DBusConnection connection) {
        try {
            var reply = yield connection.call (BUS_NAME, "/com/feralinteractive/GameMode", "com.feralinteractive.GameMode",
                "ListGames", null, new VariantType ("(a(io))"), DBusCallFlags.NONE, 1000);

            int[] pids = {};
            var games = reply.get_child_value (0);
            for (size_t i = 0; i < games.n_children (); i++) {
                pids += games.get_child_value (i).get_child_value (0).get_int32 ();
            }
            set_games (pids);
        } catch (Error e) {
            debug ("Could not list GameMode games: %s", e.message);
        }
    }

    /** Replaces the registered game process ids. Public so tests can stand in for the daemon. */
    public void set_games (int[] pids) {
        var next = new Gee.HashSet<int> ();
        foreach (var pid in pids) {
            next.add (pid);
        }

        if (next.size == game_pids.size && game_pids.contains_all (next)) {
            return;
        }

        game_pids = next;
        games_changed ();
    }

    /**
     * Whether a process is a registered game or runs under one: Wine and Proton windows belong to a child of the
     * process GameMode was told about.
     */
    public bool is_game_process (int pid) {
        if (game_pids.is_empty) {
            return false;
        }

        // Walk up a few parents; a launcher chain is shallow and this stops at init
        for (int depth = 0; pid > 1 && depth < 12; depth++) {
            if (game_pids.contains (pid)) {
                return true;
            }
            pid = parent_of (pid);
        }

        return false;
    }

    private static int parent_of (int pid) {
        try {
            string stat;
            FileUtils.get_contents ("/proc/%d/stat".printf (pid), out stat);
            // "pid (comm) S ppid ..." where comm may itself contain spaces and parentheses
            var close = stat.last_index_of_char (')');
            var fields = stat.substring (close + 2).split (" ");
            return fields.length > 1 ? int.parse (fields[1]) : 0;
        } catch (Error e) {
            return 0;
        }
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
