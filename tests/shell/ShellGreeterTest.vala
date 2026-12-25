/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/**
 * The shell of the login screen. The session type is read once per process, so the shell is started in a process
 * of the test's own.
 */
public class Gala.ShellGreeterTest : ShellTestCase {
    private const string NAME = "com.oculusdesktop.gala.Afterimage";

    private static SocketService? holder = null;
    private static GenericArray<string> heard;

    construct {
        add_test ("boot-splash-and-handover", test_greeter);
    }

    public override void set_up () {
        if (Test.subprocess ()) {
            base.set_up ();
        }
    }

    public override void tear_down () {
        if (Test.subprocess ()) {
            base.tear_down ();
        }
    }

    /** What oculus-afterimage keeps of the boot splash, and the socket it listens on. */
    protected override void before_compositor () {
        heard = new GenericArray<string> ();
        try {
            var picture = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 1280, 720);
            picture.fill (0x3366ccff);
            picture.save (Path.build_filename (Afterimage.directory, "boot-0.png"), "png");
            // One of another size would jump, and is left out
            var small = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 640, 480);
            small.fill (0);
            small.save (Path.build_filename (Afterimage.directory, "boot-1.png"), "png");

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
            if (line == null) {
                return;
            }

            heard.add (line);
            if (line == "hold") {
                yield connection.output_stream.write_all_async ("ready\n".data, Priority.DEFAULT, null, null);
            }
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private void test_greeter () {
        if (!Test.subprocess ()) {
            Environment.set_variable ("GALA_SESSION_TYPE", "greeter", true);
            Test.trap_subprocess (null, 0, (TestSubprocessFlags) 6); // G_TEST_SUBPROCESS_INHERIT_STDOUT and _STDERR
            Test.trap_assert_passed ();
            return;
        }

        wait_for_name (NAME);

        // Once its own picture is on the screen, the boot splash is told to end; the files are used up
        wait_for (() => heard.find_with_equal_func ("shown", str_equal));
        assert_false (FileUtils.test (Path.build_filename (Afterimage.directory, "boot-0.png"), FileTest.EXISTS));
        assert_false (FileUtils.test (Path.build_filename (Afterimage.directory, "boot-1.png"), FileTest.EXISTS));

        // The splash gives way to the first window
        unowned var children = stage;
        var with_splash = children.get_n_children ();
        var window = shown_window ();
        wait_for (() => stage.get_n_children () == with_splash - 1);

        // Before the session starts, what is on screen is handed to the helper to hold
        var reply = call (NAME, "/com/oculusdesktop/gala/Afterimage", NAME + ".Prepare");
        assert_true (reply.get_child_value (0).get_boolean ());
        assert_true (heard.find_with_equal_func ("hold", str_equal));
        try {
            var frame = new Gdk.Pixbuf.from_file (Path.build_filename (Afterimage.directory, "frame-0x0.png"));
            assert_cmpint (frame.width, CompareOperator.EQ, 1280);
            assert_cmpint (frame.height, CompareOperator.EQ, 720);
        } catch (Error e) {
            assert_no_error (e);
        }

        // Gone before the process, and the compositor with it, ends
        window.@delete (display.get_current_time ());
        wait_for (() => display.list_all_windows ().length () == 0);
        settle ();
    }
}
