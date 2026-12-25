/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

[DBus (name = "com.feralinteractive.GameMode")]
public class Gala.FakeGameModeDaemon : Object {
    public int client_count { get; set; default = 0; }

    [DBus (visible = false)]
    public int[] pids = {};

    [DBus (signature = "a(io)")]
    public Variant list_games () throws Error {
        var builder = new VariantBuilder (new VariantType ("a(io)"));
        foreach (var pid in pids) {
            builder.add ("(io)", pid, "/game");
        }

        return builder.end ();
    }
}

[DBus (name = "org.gnome.SessionManager")]
public class Gala.FakeSessionManager : Object {
    [DBus (visible = false)]
    public int inhibits = 0;
    [DBus (visible = false)]
    public int uninhibits = 0;

    public uint32 inhibit (string app_id, uint32 toplevel_xid, string reason, uint32 flags) throws Error {
        AtomicInt.inc (ref inhibits);
        return 7;
    }

    public void uninhibit (uint32 cookie) throws Error {
        AtomicInt.inc (ref uninhibits);
    }
}

public class Gala.GameModeTest : TestCase {
    private FakeGameModeDaemon daemon = new FakeGameModeDaemon ();
    private FakeSessionManager session = new FakeSessionManager ();
    private MainContext service_context;

    construct {
        add_test ("active-while-games-run", test_daemon);
        add_test ("game-processes", test_processes);
    }

    /* Gala calls both services synchronously, so they answer from a thread and a connection of their own */
    private void serve () {
        service_context = new MainContext ();
        var ready = new AsyncQueue<string> ();

        new Thread<bool> ("fake-services", () => {
            service_context.push_thread_default ();
            try {
                var connection = new DBusConnection.for_address_sync (
                    Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                    DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
                );
                service_connection = connection;
                connection.register_object ("/com/feralinteractive/GameMode", daemon);
                connection.register_object ("/org/gnome/SessionManager", session);
                foreach (unowned var name in new string[] { "com.feralinteractive.GameMode", "org.gnome.SessionManager" }) {
                    connection.call_sync (
                        "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                        new Variant ("(su)", name, 4), null, DBusCallFlags.NONE, -1
                    );
                }
            } catch (Error e) {
                error (e.message);
            }

            ready.push ("ready");
            new MainLoop (service_context).run ();
            return true;
        });

        ready.pop ();
    }

    private delegate bool Condition ();

    private static void wait_for (Condition done) {
        var end = get_monotonic_time () + 10 * TimeSpan.SECOND;
        while (!done () && get_monotonic_time () < end) {
            MainContext.default ().iteration (false);
            Thread.usleep (1000);
        }

        assert_true (done ());
    }

    private DBusConnection service_connection;

    private void set_client_count (int count) {
        var source = new IdleSource ();
        source.set_callback (() => {
            daemon.client_count = count;
            try {
                service_connection.emit_signal (
                    null, "/com/feralinteractive/GameMode", "org.freedesktop.DBus.Properties", "PropertiesChanged",
                    new Variant.parsed ("('com.feralinteractive.GameMode', {'ClientCount': <%i>}, @as [])", count)
                );
            } catch (Error e) {
                error (e.message);
            }

            return Source.REMOVE;
        });
        source.attach (service_context);
    }

    private void test_daemon () {
        daemon.pids = { (int) Posix.getpid () };
        serve ();

        var game_mode = GameMode.get_default ();
        assert_false (game_mode.active);
        int changes = 0;
        game_mode.games_changed.connect (() => changes++);

        wait_for (() => game_mode.is_game_process ((int) Posix.getpid ()));
        assert_cmpint (changes, CompareOperator.EQ, 1);

        set_client_count (1);
        wait_for (() => game_mode.active);
        assert_cmpint (AtomicInt.get (ref session.inhibits), CompareOperator.EQ, 1);

        set_client_count (0);
        wait_for (() => !game_mode.active);
        assert_cmpint (AtomicInt.get (ref session.uninhibits), CompareOperator.EQ, 1);
    }

    private void test_processes () {
        var game_mode = GameMode.get_default ();
        game_mode.set_games ({ (int) Posix.getpid () });

        int changes = 0;
        var handler = game_mode.games_changed.connect (() => changes++);
        game_mode.set_games ({ (int) Posix.getpid () });
        assert_cmpint (changes, CompareOperator.EQ, 0);

        try {
            // A child of a game is part of the game
            var child = new Subprocess (NONE, "sleep", "30");
            assert_true (game_mode.is_game_process (int.parse (child.get_identifier ())));
            child.force_exit ();
            child.wait ();
        } catch (Error e) {
            assert_no_error (e);
        }

        game_mode.set_games ({});
        assert_cmpint (changes, CompareOperator.EQ, 1);
        assert_false (game_mode.is_game_process ((int) Posix.getpid ()));
        game_mode.disconnect (handler);
    }
}
