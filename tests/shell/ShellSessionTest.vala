/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Stands in for gnome-session's idle detection. */
[DBus (name = "org.gnome.SessionManager.Presence")]
public class Gala.FakePresence : Object {
    public uint status { get; set; default = 0; }
    public signal void status_changed (uint new_status);
}

/** Stands in for the logout dialog of the panel. */
[DBus (name = "com.oculusdesktop.wingpanel.session.EndSessionDialog")]
public class Gala.FakeEndSessionDialog : Object {
    public signal void confirmed_logout ();
    public signal void confirmed_reboot ();
    public signal void confirmed_shutdown ();
    public signal void canceled ();
    public signal void closed ();

    [DBus (visible = false)]
    public uint opened_type = 0;

    public void open (uint type, uint timestamp, uint open_length, ObjectPath[] inhibiters) throws DBusError, IOError {
        opened_type = type;
    }
}

/** Locking, idling, remote desktop, the logout dialog and the picture that covers the start of a session. */
public class Gala.ShellSessionTest : ShellTestCase {
    private const string SCREENSAVER = "org.gnome.ScreenSaver";
    private const string SESSION_PATH = "/org/freedesktop/login1/session/dummy";

    private static FakePresence? presence = null;
    private static FakeEndSessionDialog? end_session = null;

    private static SocketService? holder = null;
    private static GenericArray<string> heard;

    construct {
        add_test ("frame-covers-the-start-of-the-session", test_afterimage);
        add_test ("lock-and-unlock", test_lock);
        add_test ("idle-suspend-and-logind", test_idle);
        add_test ("remote-desktop-client", test_remote_access);
        add_test ("logout-dialog", test_end_session);
    }

    protected override void before_compositor () {
        if (holder != null) {
            return;
        }

        // What oculus-afterimage left behind, and the socket it listens on
        heard = new GenericArray<string> ();
        try {
            var picture = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 1280, 720);
            picture.fill (0x3366ccff);
            picture.save (Path.build_filename (Afterimage.directory, "frame-0x0.png"), "png");

            holder = new SocketService ();
            holder.add_address (new UnixSocketAddress (Afterimage.socket), SocketType.STREAM, SocketProtocol.DEFAULT, null, null);
            holder.incoming.connect ((connection) => {
                read_from.begin (connection);
                return true;
            });
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private async void read_from (SocketConnection connection) {
        try {
            var line = yield new DataInputStream (connection.input_stream).read_line_async ();
            if (line != null) {
                heard.add (line);
            }
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    public override void set_up () {
        if (presence == null) {
            try {
                var session = Bus.get_sync (BusType.SESSION);
                presence = new FakePresence ();
                session.register_object ("/org/gnome/SessionManager/Presence", presence);
                own_name (session, "org.gnome.SessionManager");
                end_session = new FakeEndSessionDialog ();
                session.register_object ("/com/oculusdesktop/wingpanel/session/EndSessionDialog", end_session);
                own_name (session, "com.oculusdesktop.wingpanel.session.EndSessionDialog");
            } catch (Error e) {
                assert_no_error (e);
            }
        }

        // The stand-in for gnome-session takes no environment variables
        allow_warning ("for gnome-session");
        base.set_up ();
        wait_for_name (SCREENSAVER);
        wait_for_name ("com.oculusdesktop.gala");
        sleep (300);
    }

    private Variant screensaver (string method, Variant? parameters = null) {
        string? error_message;
        var reply = call (SCREENSAVER, "/org/gnome/ScreenSaver", SCREENSAVER + "." + method, parameters, out error_message);
        assert_null (error_message);
        return reply;
    }

    private bool screensaver_active () {
        return screensaver ("GetActive").get_child_value (0).get_boolean ();
    }

    private unowned SessionLocker locker { get { return wm.screensaver.session_locker; } }

    private void test_afterimage () {
        unowned var afterimage = Afterimage.get_default ();
        wait_for (() => !afterimage.showing);
        wait_for (() => heard.find_with_equal_func ("release", str_equal));
        assert_false (afterimage.covers_screen ());
        // A frame left behind must not show up in a later session
        assert_false (FileUtils.test (Path.build_filename (Afterimage.directory, "frame-0x0.png"), FileTest.EXISTS));

        // Only the greeter hands a frame over
        var reply = call ("com.oculusdesktop.gala.Afterimage", "/com/oculusdesktop/gala/Afterimage",
            "com.oculusdesktop.gala.Afterimage.Prepare");
        assert_false (reply.get_child_value (0).get_boolean ());
    }

    private void test_lock () {
        assert_false (screensaver_active ());
        assert_cmpuint (screensaver ("GetActiveTime").get_child_value (0).get_uint32 (), CompareOperator.EQ, 0);

        screensaver ("Lock");
        wait_for (() => locker.active);
        assert_true (screensaver_active ());
        assert_true (locker.is_locked);
        assert_true (wm.is_modal ());

        // A second lock changes nothing; the time it has been active counts up
        screensaver ("Lock");
        sleep (1100);
        assert_cmpuint (screensaver ("GetActiveTime").get_child_value (0).get_uint32 (), CompareOperator.GE, 1);

        // Any activity brings up the greeter
        press ({ Clutter.Key.space });
        wait_for (() => locker.in_greeter);
        assert_false (locker.visible);
        wait_for (() => "--lock" in program_log ("com.oculusdesktop.greeter"));

        // logind says the password was right
        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Unlock");
        wait_for (() => !locker.in_greeter);
        assert_false (locker.is_locked);
        assert_false (screensaver_active ());

        // Without the lock screen, a screensaver goes away at the first key
        new GLib.Settings ("org.gnome.desktop.screensaver").set_boolean ("lock-enabled", false);
        screensaver ("SetActive", new Variant ("(b)", true));
        wait_for (() => locker.active);
        assert_true (screensaver_active ());
        assert_false (locker.is_locked);
        press ({ Clutter.Key.space });
        wait_for (() => !locker.active);
        assert_false (screensaver_active ());

        screensaver ("SetActive", new Variant ("(b)", true));
        screensaver ("SetActive", new Variant ("(b)", false));
        assert_false (screensaver_active ());

        // Input while the screen is still fading out brings up the greeter; the screen is locked all the same
        screensaver ("Lock");
        press ({ Clutter.Key.space });
        wait_for (() => locker.in_greeter);
        assert_true (screensaver_active ());
        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Unlock");
        wait_for (() => !locker.in_greeter);

        // An administrator can forbid locking
        new GLib.Settings ("org.gnome.desktop.lockdown").set_boolean ("disable-lock-screen", true);
        screensaver ("Lock");
        settle ();
        assert_false (locker.is_locked);
        assert_false (screensaver_active ());

        // The settings outlive the test
        new GLib.Settings ("org.gnome.desktop.lockdown").reset ("disable-lock-screen");
        new GLib.Settings ("org.gnome.desktop.screensaver").reset ("lock-enabled");
    }

    private void test_idle () {
        presence.status = 3;
        presence.status_changed (3);
        wait_for (() => locker.active);
        assert_true (screensaver_active ());
        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Unlock");
        wait_for (() => !locker.active);
        assert_false (screensaver_active ());

        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Lock");
        wait_for (() => locker.is_locked);
        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Unlock");
        wait_for (() => !locker.is_locked);

        // Before suspending, and again on resume when the greeter is shown
        emit_system_signal ("/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
            { new Variant.boolean (true) });
        wait_for (() => locker.is_locked);
        emit_system_signal ("/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
            { new Variant.boolean (false) });
        wait_for (() => locker.in_greeter);
        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Unlock");
        wait_for (() => !locker.in_greeter);
    }

    private Variant remote (string method, Variant? parameters = null, out string? error_message = null) {
        return call ("com.oculusdesktop.gala", "/com/oculusdesktop/gala/RemoteAccess",
            "com.oculusdesktop.gala.RemoteAccess." + method, parameters, out error_message);
    }

    private bool remote_flag (string method) {
        return remote (method).get_child_value (0).get_boolean ();
    }

    private void test_remote_access () {
        var marker = Path.build_filename (Environment.get_user_runtime_dir (), "oculus-remote-client");
        assert_false (remote_flag ("GetActive"));
        assert_false (remote_flag ("GetRemoteDesktopClient"));
        assert_false (remote_flag ("GetLocked"));
        remote ("StopAll");

        // A client connecting locks the screen and leaves the mark that turns the PIN off
        remote ("SetRemoteDesktopClient", new Variant ("(b)", true));
        assert_true (remote_flag ("GetRemoteDesktopClient"));
        assert_true (remote_flag ("GetLocked"));
        assert_true (FileUtils.test (marker, FileTest.EXISTS));
        wait_for (() => locker.in_greeter);
        remote ("SetRemoteDesktopClient", new Variant ("(b)", true));

        remote ("SetRemoteDesktopClient", new Variant ("(b)", false));
        assert_false (remote_flag ("GetRemoteDesktopClient"));
        assert_false (FileUtils.test (marker, FileTest.EXISTS));
        assert_true (remote_flag ("GetLocked"));
        emit_system_signal (SESSION_PATH, "org.freedesktop.login1.Session", "Unlock");
        wait_for (() => !locker.is_locked && !locker.in_greeter);

        // A server that goes away is taken as its client leaving
        try {
            var server = new DBusConnection.for_address_sync (
                Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
            var connected = false;
            server.call.begin (
                "com.oculusdesktop.gala", "/com/oculusdesktop/gala/RemoteAccess", "com.oculusdesktop.gala.RemoteAccess",
                "SetRemoteDesktopClient", new Variant ("(b)", true), null, DBusCallFlags.NONE, -1, null,
                () => { connected = true; });
            wait_for (() => connected);
            assert_true (remote_flag ("GetRemoteDesktopClient"));

            // Another server is turned away while this one has its client
            string? error_message;
            remote ("SetRemoteDesktopClient", new Variant ("(b)", true), out error_message);
            assert_true ("Another remote desktop client" in error_message);

            server.close_sync ();
        } catch (Error e) {
            assert_no_error (e);
        }

        // The mark is taken away as the server is noticed to be gone
        wait_for (() => !FileUtils.test (marker, FileTest.EXISTS));
        assert_false (remote_flag ("GetRemoteDesktopClient"));
    }

    private void test_end_session () {
        var name = "org.gnome.SessionManager.EndSessionDialog";
        wait_for_name (name);
        sleep (300);

        string? error_message;
        call (name, "/org/gnome/SessionManager/EndSessionDialog", name + ".Open",
            new Variant ("(uuu@ao)", 2u, 0u, 60u, new Variant.objv ({})), out error_message);
        assert_null (error_message);
        assert_cmpuint (end_session.opened_type, CompareOperator.EQ, 2);

        // What the panel's dialog decides is passed on to the session manager
        var seen = new GenericArray<string> ();
        try {
            var connection = Bus.get_sync (BusType.SESSION);
            var subscription = connection.signal_subscribe (name, name, null, null, null, DBusSignalFlags.NONE,
                (c, sender, path, iface, signal_name) => seen.add (signal_name));
            end_session.confirmed_logout ();
            end_session.confirmed_reboot ();
            end_session.confirmed_shutdown ();
            end_session.canceled ();
            end_session.closed ();
            wait_for (() => seen.length == 5);
            assert_cmpstr (seen[0], CompareOperator.EQ, "ConfirmedLogout");
            assert_cmpstr (seen[4], CompareOperator.EQ, "Closed");
            connection.signal_unsubscribe (subscription);
        } catch (Error e) {
            assert_no_error (e);
        }
    }
}
