/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** The real window manager, remembered so that tests can drive it. */
public class Gala.TestShellPlugin : WindowManagerGala {
    public static unowned TestShellPlugin? instance;

    construct {
        instance = this;
    }
}

/**
 * Base for tests of the running shell. Everything the shell reads or writes is inside a private directory: HOME,
 * the XDG dirs, and the programs it launches, which are scripts that only record how they were called.
 */
public abstract class Gala.ShellTestCase : WindowTestCase {
    private static string? root;
    protected static string private_root { get { return root; } }

    protected unowned TestShellPlugin wm { get { return TestShellPlugin.instance; } }

    protected override Type plugin_type { get { return typeof (TestShellPlugin); } }

    /* Warnings and criticals fail the test, apart from those the running shell is known to print and those a
     * test says it provokes. Mutter logs structured messages, which only a log writer can see. */
    private static string[] allowed_warnings;
    private static GenericArray<string>? unexpected;

    /** A warning containing `part` is expected from here on; tests use it for the error paths they take. */
    protected static void allow_warning (string part) {
        allowed_warnings += part;
    }

    private static void check_message (LogLevelFlags level, string message) {
        if ((level & (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL | LogLevelFlags.LEVEL_WARNING)) == 0) {
            return;
        }

        stderr.printf ("# log: %s\n", message);
        foreach (unowned var part in allowed_warnings) {
            if (part in message) {
                return;
            }
        }

        unexpected.add (message);
    }

    private static LogWriterOutput write_log (LogLevelFlags level, LogField[] fields) {
        foreach (unowned var field in fields) {
            if (field.key == "MESSAGE") {
                check_message (level, (string) field.value);
            }
        }

        return HANDLED;
    }

    private static void handle_log (string? domain, LogLevelFlags level, string message) {
        check_message (level, message);
    }

    private static void watch_log () {
        if (unexpected == null) {
            unexpected = new GenericArray<string> ();
            // Gala adds keybindings mutter already has, upstream too
            allow_warning ("Trying to re-add keybinding");
            // Test containers have no icon theme
            allow_warning ("Could not load icon pixbuf");
            // Mutter's own complaint about the test client answering a ping late
            allow_warning ("with a bad serial");
            // Tests give keys to actions that already had other ones
            allow_warning ("Overwriting existing binding");
            Log.set_writer_func (write_log);
        }

        // Older style messages do not pass the writer
        Log.set_default_handler (handle_log);
        Log.set_always_fatal (LogLevelFlags.FLAG_RECURSION | LogLevelFlags.LEVEL_ERROR);
    }

    public override void tear_down () {
        base.tear_down ();

        for (int i = 0; i < unexpected.length; i++) {
            stderr.printf ("# unexpected warning: %s\n", unexpected[i]);
        }
        assert_cmpint (unexpected.length, CompareOperator.EQ, 0);
    }

    public override void set_up () {
        if (root == null) {
            make_private_dirs ();
        }

        watch_log ();
        start_services ();

        // Never the machine's own: the shell deletes what it finds there
        typeof (Afterimage).class_ref (); // which sets the defaults
        var afterimage = Path.build_filename (root, "afterimage");
        DirUtils.create (afterimage, 0700);
        Afterimage.directory = afterimage;
        Afterimage.socket = Path.build_filename (afterimage, "hold.sock");
        before_compositor ();

        base.set_up ();
    }

    /** Called before each test, the first time before the shell starts. */
    protected virtual void before_compositor () {
    }

    protected static FakeNotifications notifications;

    /* What the shell expects to find on the buses when it starts */
    private void start_services () {
        if (notifications != null) {
            return;
        }

        try {
            var session = Bus.get_sync (BusType.SESSION);
            notifications = new FakeNotifications ();
            session.register_object ("/org/freedesktop/Notifications", notifications);
            own_name (session, "org.freedesktop.Notifications");

            // The mocked logind of the runner lacks these
            var system = Bus.get_sync (BusType.SYSTEM);
            add_mock_method (system, "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "GetSession", "s", "o",
                "ret = '/org/freedesktop/login1/session/' + args[0]");
            add_mock_method (system, "/org/freedesktop/login1/session/dummy", "org.freedesktop.login1.Session",
                "SetLockedHint", "b", "", "");
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    protected static void own_name (DBusConnection connection, string name) throws Error {
        connection.call_sync (
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
            new Variant ("(su)", name, 4), null, DBusCallFlags.NONE, -1
        );
    }

    protected static void add_mock_method (
        DBusConnection system, string path, string interface_name, string method, string in_signature,
        string out_signature, string code
    ) throws Error {
        system.call_sync (
            "org.freedesktop.login1", path, "org.freedesktop.DBus.Mock", "AddMethod",
            new Variant ("(sssss)", interface_name, method, in_signature, out_signature, code), null,
            DBusCallFlags.NONE, -1
        );
    }

    protected override void compositor_started () {
        // As Main.vala does around the start of the compositor
        typeof (Gala.Utils).class_ref ();
        Gala.init_pantheon_shell (context);
        Gala.init_server_decorations (context);
        Gala.init_desktop_shell (context);
        Gala.init_idle_notify (context);
    }

    /** A signal from the mocked system services. */
    protected static void emit_system_signal (string path, string interface_name, string name, Variant[] args = {}) {
        try {
            var signature = "";
            var builder = new VariantBuilder (new VariantType ("av"));
            foreach (unowned var arg in args) {
                signature += arg.get_type_string ();
                builder.add ("v", arg);
            }

            Bus.get_sync (BusType.SYSTEM).call_sync (
                "org.freedesktop.login1", path, "org.freedesktop.DBus.Mock", "EmitSignal",
                new Variant ("(sss@av)", interface_name, name, signature, builder.end ()), null,
                DBusCallFlags.NONE, -1
            );
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private static void make_private_dirs () {
        try {
            root = DirUtils.make_tmp ("gala-shell-test-XXXXXX");
        } catch (Error e) {
            assert_no_error (e);
        }

        string[,] dirs = {
            { "HOME", "home" },
            { "XDG_RUNTIME_DIR", "run" },
            { "XDG_CONFIG_HOME", "config" },
            { "XDG_DATA_HOME", "data" },
            { "XDG_CACHE_HOME", "cache" },
            { "XDG_STATE_HOME", "state" }
        };
        for (int i = 0; i < dirs.length[0]; i++) {
            var path = Path.build_filename (root, dirs[i, 1]);
            assert_cmpint (DirUtils.create (path, 0700), CompareOperator.EQ, 0);
            Environment.set_variable (dirs[i, 0], path, true);
        }

        assert_cmpint (DirUtils.create (Path.build_filename (root, "bin"), 0700), CompareOperator.EQ, 0);
        // Only the applications a test installs, and those of the system
        Environment.set_variable ("XDG_CURRENT_DESKTOP", "Test", true);
        Environment.set_variable ("PATH", Path.build_filename (root, "bin") + ":" + Environment.get_variable ("PATH"), true);
        Environment.unset_variable ("NOTIFY_SOCKET");
        // The session the mocked logind of the runner has
        Environment.set_variable ("XDG_SESSION_ID", "dummy", true);

        var pictures = Path.build_filename (root, "Pictures");
        assert_cmpint (DirUtils.create (pictures, 0700), CompareOperator.EQ, 0);
        write_file (Path.build_filename (root, "config", "user-dirs.dirs"), "XDG_PICTURES_DIR=\"%s\"\n".printf (pictures));

        // The default file manager and picture viewer
        assert_cmpint (DirUtils.create (Path.build_filename (root, "data", "applications"), 0700), CompareOperator.EQ, 0);
        fake_app ("test-files.desktop", "Test Files", "test-files", "inode/directory;");
        fake_app ("test-photos.desktop", "Test Photos", "test-photos", "image/png;");
        write_file (Path.build_filename (root, "config", "mimeapps.list"),
            "[Default Applications]\ninode/directory=test-files.desktop\nimage/png=test-photos.desktop\n");

        // No panels or dock are started
        write_file (Path.build_filename (root, "config", "io.elementary.desktop.wm.shell"), "");

        foreach (unowned var program in new string[] {
            "gala-daemon", "com.oculusdesktop.notifications", "com.oculusdesktop.greeter", "dbus-send", "com.oculusdesktop.wingpanel"
        }) {
            // The daemon and the greeter stay up, or they would be started again every second
            var stays = program == "gala-daemon" || program == "com.oculusdesktop.greeter"
                || program == "com.oculusdesktop.notifications";
            // Gone as soon as the test process is
            fake_program (program, stays ? "exec tail --pid=$PPID -f /dev/null > /dev/null 2>&1" : "");
        }
    }

    private Clutter.VirtualInputDevice? keyboard;
    private Clutter.VirtualInputDevice? mouse;

    protected unowned Meta.Display display { get { return context.get_display (); } }
    protected unowned Meta.WorkspaceManager workspaces { get { return context.get_display ().get_workspace_manager (); } }

    protected int active_workspace { get { return workspaces.get_active_workspace_index (); } }

    /** Runs the main loop for a while, for things that must not happen or that have no sign of being done. */
    protected void sleep (uint milliseconds) {
        Timeout.add_once (milliseconds, () => quit_main_loop ());
        run_main_loop ();
    }

    /** Lets everything that is queued or animating run its course. */
    protected void settle () {
        sleep (600);
    }

    /** A client window that is mapped, shown and focused. */
    protected Meta.Window shown_window (int width = 400, int height = 300) {
        var window = open_window (width, height);
        wait_for (() => {
            var actor = (Meta.WindowActor) window.get_compositor_private ();
            return actor != null && window.get_frame_rect ().width > 0;
        });
        window.activate (display.get_current_time ());
        wait_for (() => display.focus_window == window);
        settle ();
        return window;
    }

    protected void create_input_devices () {
        if (keyboard != null) {
            return;
        }

        unowned var seat = stage.get_context ().get_backend ().get_default_seat ();
        keyboard = seat.create_virtual_device (Clutter.InputDeviceType.KEYBOARD_DEVICE);
        mouse = seat.create_virtual_device (Clutter.InputDeviceType.POINTER_DEVICE);
        sleep (100);
    }

    protected void key_down (uint keyval) {
        create_input_devices ();
        keyboard.notify_keyval (get_monotonic_time (), keyval, Clutter.KeyState.PRESSED);
        sleep (20);
    }

    protected void key_up (uint keyval) {
        keyboard.notify_keyval (get_monotonic_time (), keyval, Clutter.KeyState.RELEASED);
        sleep (20);
    }

    /** Presses the keys in order and releases them in reverse order. */
    protected void press (uint[] keyvals) {
        foreach (var keyval in keyvals) {
            key_down (keyval);
        }

        for (int i = keyvals.length - 1; i >= 0; i--) {
            key_up (keyvals[i]);
        }

        settle ();
    }

    protected void move_pointer (double x, double y) {
        create_input_devices ();
        mouse.notify_absolute_motion (get_monotonic_time (), x, y);
        sleep (50);
    }

    protected void button_down (uint button = Clutter.Button.PRIMARY) {
        create_input_devices ();
        mouse.notify_button (get_monotonic_time (), button, Clutter.ButtonState.PRESSED);
        sleep (50);
    }

    protected void button_up (uint button = Clutter.Button.PRIMARY) {
        mouse.notify_button (get_monotonic_time (), button, Clutter.ButtonState.RELEASED);
        sleep (50);
    }

    protected void click (double x, double y, uint button = Clutter.Button.PRIMARY) {
        move_pointer (x, y);
        button_down (button);
        button_up (button);
        settle ();
    }

    protected void scroll (Clutter.ScrollDirection direction) {
        create_input_devices ();
        mouse.notify_discrete_scroll (get_monotonic_time (), direction, Clutter.ScrollSource.WHEEL);
        settle ();
    }

    /** The descendants of `root` that are of the type, in painting order. */
    protected static GenericArray<unowned Clutter.Actor> find_actors (Clutter.Actor root, Type type) {
        var found = new GenericArray<unowned Clutter.Actor> ();
        collect_actors (root, type, found);
        return found;
    }

    private static void collect_actors (Clutter.Actor root, Type type, GenericArray<unowned Clutter.Actor> found) {
        for (unowned var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child.get_type ().is_a (type)) {
                found.add (child);
            }

            collect_actors (child, type, found);
        }
    }

    protected unowned Clutter.Actor find_actor (Type type) {
        var found = find_actors (stage, type);
        assert_cmpint (found.length, CompareOperator.GT, 0);
        return found[0];
    }

    /** A method call on its way over the session bus. */
    protected class PendingCall {
        public bool done = false;
        public Variant? reply = null;
        public string? error_message = null;
    }

    /** Calls a method as another program would; the reply arrives while the main loop runs. */
    protected PendingCall begin_call (string name, string path, string method, Variant? parameters = null) {
        var pending = new PendingCall ();
        var dot = method.last_index_of_char ('.');

        try {
            var connection = Bus.get_sync (BusType.SESSION);
            connection.call.begin (
                name, path, method.substring (0, dot), method.substring (dot + 1), parameters, null,
                DBusCallFlags.NONE, 15000, null, (obj, res) => {
                    try {
                        pending.reply = connection.call.end (res);
                    } catch (Error e) {
                        pending.error_message = e.message;
                    }

                    pending.done = true;
                });
        } catch (Error e) {
            assert_no_error (e);
        }

        return pending;
    }

    protected Variant finish_call (PendingCall pending, out string? error_message = null) {
        wait_for (() => pending.done);
        error_message = pending.error_message;
        return pending.reply ?? new Variant ("()");
    }

    protected Variant call (
        string name, string path, string method, Variant? parameters = null, out string? error_message = null
    ) {
        return finish_call (begin_call (name, path, method, parameters), out error_message);
    }

    /** Waits for a name the shell takes on the session bus. */
    protected void wait_for_name (string name) {
        var owned_now = false;
        var watch = Bus.watch_name (BusType.SESSION, name, NONE, () => owned_now = true);
        wait_for (() => owned_now);
        Bus.unwatch_name (watch);
    }

    protected static void write_file (string path, string content) {
        try {
            FileUtils.set_contents (path, content);
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    /** A program on PATH that records its arguments and then runs `body`. */
    protected static void fake_program (string name, string body = "") {
        var path = Path.build_filename (root, "bin", name);
        write_file (path, "#!/bin/sh\necho \"$*\" >> '%s/%s.log'\n%s\n".printf (root, name, body));
        assert_cmpint (FileUtils.chmod (path, 0755), CompareOperator.EQ, 0);
    }

    /** An installed application whose program only records how it was started. */
    protected static void fake_app (string desktop_id, string name, string program, string mime_types = "", string extra = "") {
        fake_program (program);
        write_file (Path.build_filename (root, "data", "applications", desktop_id),
            "[Desktop Entry]\nType=Application\nName=%s\nExec=%s/bin/%s %%U\nMimeType=%s\n%s".printf (
                name, root, program, mime_types, extra));
    }

    protected static string program_log (string name) {
        string contents = "";
        try {
            FileUtils.get_contents (Path.build_filename (root, name + ".log"), out contents);
        } catch (Error e) {
            return "";
        }

        return contents;
    }

    public static void remove_private_dirs () {
        if (root != null) {
            remove_tree (File.new_for_path (root));
        }
    }

    private static void remove_tree (File file) {
        try {
            if (file.query_file_type (NOFOLLOW_SYMLINKS) == DIRECTORY) {
                var children = file.enumerate_children (FileAttribute.STANDARD_NAME, NOFOLLOW_SYMLINKS);
                FileInfo info;
                while ((info = children.next_file ()) != null) {
                    remove_tree (file.get_child (info.get_name ()));
                }
            }

            file.delete ();
        } catch (Error e) {
            debug ("Could not remove %s: %s", file.get_path (), e.message);
        }
    }
}
