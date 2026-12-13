/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

/**
 * Base for tests that open real client windows in the headless Mutter of {@link MutterTestCase}. The client
 * (GALA_TEST_CLIENT) is a separate process pointed at the test compositor's private socket and never at the
 * live desktop. Windows are closed again, and waited for, after every test.
 */
public abstract class Gala.WindowTestCase : MutterTestCase {
    protected const string DISPLAY_NAME = "wayland-1"; // keep in step with MutterTestCase.MUTTER_ARGS
    protected const uint TIMEOUT_SECONDS = 15;

    protected delegate bool Condition ();

    protected GenericArray<Subprocess> clients = new GenericArray<Subprocess> ();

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

        // Let the windows go before the next test starts, so that it begins with an empty display
        wait_for (() => context.get_display ().list_all_windows ().length () == 0);

        base.tear_down ();
    }

    protected Meta.Window open_window (
        int width, int height, int min_width = 0, int min_height = 0, string mode = ""
    ) {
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
                client_path, width.to_string (), height.to_string (), min_width.to_string (), min_height.to_string (), mode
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
    protected void wait_for (owned Condition done) {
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
}
