/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

/**
 * Phase 0 spike for auto-tiling (docs/adr/0018-gala-auto-tiling.md): can a test open real client windows in
 * the headless Mutter that MutterTestCase starts, see them as Meta.Window and move and resize them the way
 * the tiling manager will? The client is a separate process that is pointed at the test compositor's socket
 * and never at the live desktop.
 */
public class Gala.WindowSpikeTest : MutterTestCase {
    private const string DISPLAY_NAME = "wayland-1"; // keep in step with MutterTestCase.MUTTER_ARGS
    private const uint TIMEOUT_SECONDS = 15;

    private GenericArray<Subprocess> clients = new GenericArray<Subprocess> ();

    construct {
        add_test ("A client window shows up as a Meta.Window", test_window_appears);
        add_test ("A window can be moved and resized with move_resize_frame", test_move_resize);
        add_test ("A window is not made smaller than its minimum size", test_min_size);
        add_test ("Closing the client removes the window", test_window_removed);
    }

    public override void set_up () {
        base.set_up ();
        // Windows are only shown once the compositor's stage is up
        stage.show ();
    }

    public override void tear_down () {
        for (int i = 0; i < clients.length; i++) {
            clients[i].force_exit ();
        }
        clients = new GenericArray<Subprocess> ();
        base.tear_down ();
    }

    private Meta.Window open_window (int width, int height, int min_width = 0, int min_height = 0) {
        var display = context.get_display ();
        Meta.Window? created = null;

        var handler = display.window_created.connect ((window) => {
            created = window;
            quit_main_loop ();
        });

        var launcher = new SubprocessLauncher (NONE);
        // Never inherit the live desktop's display: the client talks to the test compositor or to nothing
        launcher.unsetenv ("DISPLAY");
        launcher.setenv ("WAYLAND_DISPLAY", DISPLAY_NAME, true);
        launcher.setenv ("GDK_BACKEND", "wayland", true);
        launcher.setenv ("GSK_RENDERER", "cairo", true);
        launcher.setenv ("GTK_A11Y", "none", true);
        launcher.setenv ("NO_AT_BRIDGE", "1", true);

        var client_path = Environment.get_variable ("GALA_TEST_CLIENT");
        assert_true (client_path != null);

        try {
            var client = launcher.spawnv ({
                client_path, width.to_string (), height.to_string (), min_width.to_string (), min_height.to_string ()
            });
            clients.add (client);
        } catch (Error e) {
            assert_no_error (e);
        }

        uint timeout = 0;
        timeout = Timeout.add_seconds (TIMEOUT_SECONDS, () => {
            timeout = 0;
            quit_main_loop ();
            return Source.REMOVE;
        });

        run_main_loop ();
        if (timeout != 0) {
            Source.remove (timeout);
        }
        display.disconnect (handler);

        assert_true (created != null);
        return created;
    }

    /** Runs the main loop until `done` is true, or fails after a timeout. */
    private void wait_for (owned Gala.WindowSpikeTest.Condition done) {
        if (done ()) {
            return;
        }

        uint poll = 0;
        uint timeout = 0;
        poll = Timeout.add (50, () => {
            if (done ()) {
                poll = 0;
                quit_main_loop ();
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });
        timeout = Timeout.add_seconds (TIMEOUT_SECONDS, () => {
            timeout = 0;
            quit_main_loop ();
            return Source.REMOVE;
        });

        run_main_loop ();
        if (timeout != 0) {
            Source.remove (timeout);
        }
        if (poll != 0) {
            Source.remove (poll);
        }
        assert_true (done ());
    }

    private delegate bool Condition ();

    private void test_window_appears () {
        var window = open_window (400, 300);
        assert_true (window.get_window_type () == Meta.WindowType.NORMAL);

        wait_for (() => window.get_frame_rect ().width > 0);
        var frame = window.get_frame_rect ();
        assert_true (frame.width > 0 && frame.height > 0);
        message ("window %s opened at %d,%d %dx%d", window.title ?? "?", frame.x, frame.y, frame.width, frame.height);
    }

    private void test_move_resize () {
        var window = open_window (400, 300);
        wait_for (() => window.get_frame_rect ().width > 0);

        window.move_resize_frame (false, 100, 80, 640, 360);
        wait_for (() => {
            var f = window.get_frame_rect ();
            return f.x == 100 && f.y == 80 && f.width == 640 && f.height == 360;
        });

        window.move_resize_frame (false, 0, 0, 500, 500);
        wait_for (() => {
            var f = window.get_frame_rect ();
            return f.width == 500 && f.height == 500;
        });
    }

    private void test_min_size () {
        var window = open_window (400, 300, 350, 250);
        wait_for (() => window.get_frame_rect ().width > 0);

        // Asking for less than the client's minimum: the window must not go below what it asked for
        window.move_resize_frame (false, 0, 0, 100, 100);
        wait_for (() => {
            var f = window.get_frame_rect ();
            return f.width != 400 || f.height != 300;
        });

        var frame = window.get_frame_rect ();
        message ("asked for 100x100 with a 350x250 minimum, got %dx%d", frame.width, frame.height);
        assert_true (frame.width >= 350 && frame.height >= 250);
    }

    private void test_window_removed () {
        var window = open_window (400, 300);
        wait_for (() => window.get_frame_rect ().width > 0);

        bool removed = false;
        window.unmanaged.connect (() => { removed = true; });

        clients[clients.length - 1].force_exit ();
        wait_for (() => removed);
    }
}
