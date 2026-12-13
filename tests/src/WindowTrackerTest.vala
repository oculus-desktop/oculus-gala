/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** A closed window must not stay with an app, or the Dock keeps showing something that can't be closed. */
public class Gala.WindowTrackerTest : WindowTestCase {
    private WindowTracker? tracker;

    construct {
        add_test ("A closed window that gained a parent is forgotten", test_reparented_window);
    }

    private static uint tracked_windows () {
        uint count = 0;
        foreach (unowned var app in Gala.AppSystem.get_default ().get_running_apps ()) {
            count += app.get_windows ().length ();
        }

        return count;
    }

    /** Gives the child window an app other than its parent's. The test runner's data directory is a temporary one. */
    private static void install_child_launcher () {
        assert_true (Environment.get_user_data_dir ().has_prefix ("/tmp/mutter-testroot"));

        var dir = Path.build_filename (Environment.get_user_data_dir (), "applications");
        DirUtils.create_with_parents (dir, 0755);
        try {
            FileUtils.set_contents (
                Path.build_filename (dir, "gala-test-child.desktop"),
                "[Desktop Entry]\nType=Application\nName=Gala test child\nExec=true\nStartupWMClass=gala-test-child\n"
            );
        } catch (FileError e) {
            assert_no_error (e);
        }
    }

    private void test_reparented_window () {
        install_child_launcher ();
        // The list of installed apps is read in the background
        wait_for (() => Gala.AppSystem.get_default ().lookup_startup_wmclass ("gala-test-child") != null);

        unowned var display = context.get_display ();
        tracker = new WindowTracker ();
        tracker.init (display);

        open_window (400, 300, 0, 0, "adopt-and-close");
        wait_for (() => tracked_windows () == 2);
        wait_for (() => display.list_all_windows ().length () == 1);

        assert_cmpuint (tracked_windows (), EQ, 1);
    }
}
