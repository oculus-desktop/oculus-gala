/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** org.gnome.Shell.Screenshot, as the portal and the Screenshot app use it, and the screenshot keys. */
public class Gala.ShellScreenshotTest : ShellTestCase {
    private const string NAME = "org.gnome.Shell.Screenshot";
    private const string PATH = "/org/gnome/Shell/Screenshot";

    construct {
        add_test ("only-for-the-portal", test_access);
        add_test ("whole-screen-and-area", test_screen_and_area);
        add_test ("window", test_window);
        add_test ("select-area", test_select_area);
        add_test ("pick-colour", test_pick_color);
        add_test ("conceal-and-flash", test_conceal_and_flash);
        add_test ("keys", test_keys);
    }

    public override void set_up () {
        base.set_up ();
        wait_for_name (NAME);
    }

    private void be_the_screenshot_app () {
        try {
            own_name (Bus.get_sync (BusType.SESSION), "com.oculusdesktop.screenshot");
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private Variant request (string method, Variant? parameters, out string? error_message = null) {
        return call (NAME, PATH, NAME + "." + method, parameters, out error_message);
    }

    /** The size of a saved picture. */
    private void assert_picture (string path, int width, int height) {
        try {
            var pixbuf = new Gdk.Pixbuf.from_file (path);
            assert_cmpint (pixbuf.width, CompareOperator.EQ, width);
            assert_cmpint (pixbuf.height, CompareOperator.EQ, height);
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    /** The two pictures have the same colour at each (x, y) pair of `points`. */
    private void assert_same_pixels (string first, string second, int[] points) {
        try {
            var a = new Gdk.Pixbuf.from_file (first);
            var b = new Gdk.Pixbuf.from_file (second);
            for (int i = 0; i < points.length; i += 2) {
                assert_cmpstr (pixel (a, points[i], points[i + 1]), CompareOperator.EQ, pixel (b, points[i], points[i + 1]));
            }
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private static string pixel (Gdk.Pixbuf picture, int x, int y) {
        var offset = y * picture.rowstride + x * picture.n_channels;
        unowned var data = picture.get_pixels_with_length ();
        return "%02x%02x%02x".printf (data[offset], data[offset + 1], data[offset + 2]);
    }

    private void test_access () {
        string? error_message;
        request ("Screenshot", new Variant ("(bbs)", false, false, "no.png"), out error_message);
        assert_true ("restricted to the portal" in error_message);
        request ("ScreenshotArea", new Variant ("(iiiibs)", 0, 0, 10, 10, false, "no.png"), out error_message);
        assert_true ("restricted to the portal" in error_message);
        request ("FlashArea", new Variant ("(iiii)", 0, 0, 10, 10), out error_message);
        assert_true ("restricted to the portal" in error_message);
    }

    private void test_screen_and_area () {
        be_the_screenshot_app ();
        var pictures = Path.build_filename (private_root, "Pictures", "Screenshots");

        var reply = request ("Screenshot", new Variant ("(bbs)", true, true, "whole"));
        assert_true (reply.get_child_value (0).get_boolean ());
        var used = reply.get_child_value (1).get_string ();
        assert_cmpstr (used, CompareOperator.EQ, Path.build_filename (pictures, "whole.png"));
        assert_picture (used, 1280, 720);

        var absolute = Path.build_filename (private_root, "area.png");
        reply = request ("ScreenshotArea", new Variant ("(iiiibs)", 10, 20, 300, 200, false, absolute));
        assert_true (reply.get_child_value (0).get_boolean ());
        assert_picture (absolute, 300, 200);

        // Without a filename it goes to the clipboard
        reply = request ("ScreenshotArea", new Variant ("(iiiibs)", 0, 0, 40, 30, false, ""));
        assert_true (reply.get_child_value (0).get_boolean ());
        assert_cmpstr (reply.get_child_value (1).get_string (), CompareOperator.EQ, "");
        unowned var selection = display.get_selection ();
        var types = selection.get_mimetypes (Meta.SelectionType.SELECTION_CLIPBOARD);
        assert_cmpstr (types.data, CompareOperator.EQ, "image/png");

        // Where nothing can be written the call says it did not work
        allow_warning ("could not save file");
        string? error_message;
        request ("ScreenshotArea", new Variant ("(iiiibs)", 0, 0, 40, 30, false, "/nonexistent/x.png"), out error_message);
        assert_true ("Failed to save image" in error_message);
    }

    private void test_window () {
        be_the_screenshot_app ();
        var window = shown_window (400, 300);
        var frame = window.get_frame_rect ();

        var path = Path.build_filename (private_root, "window.png");
        var reply = request ("ScreenshotWindow", new Variant ("(bbbs)", true, true, false, path));
        assert_true (reply.get_child_value (0).get_boolean ());
        // With the frame, the shadow the client draws around it is part of the picture
        var buffer = window.get_buffer_rect ();
        assert_picture (path, buffer.width, buffer.height);

        reply = request ("ScreenshotWindow", new Variant ("(bbbs)", false, false, false, path));
        assert_true (reply.get_child_value (0).get_boolean ());
        assert_picture (path, frame.width, frame.height);

        // It shows the window as it is on the screen
        var area = Path.build_filename (private_root, "window-area.png");
        request ("ScreenshotArea", new Variant ("(iiiibs)", frame.x, frame.y, frame.width, frame.height, false, area));
        assert_same_pixels (path, area, { frame.width / 2, 10, frame.width / 2, frame.height / 2, 20, frame.height - 20 });

        window.@delete (display.get_current_time ());
        wait_for (() => display.focus_window == null);
        string? error_message;
        request ("ScreenshotWindow", new Variant ("(bbbs)", true, false, false, path), out error_message);
        assert_nonnull (error_message);
    }

    private void test_select_area () {
        be_the_screenshot_app ();

        var pending = begin_call (NAME, PATH, NAME + ".SelectArea");
        wait_for (() => wm.is_modal ());
        settle ();
        move_pointer (100, 100);
        button_down ();
        move_pointer (200, 150);
        move_pointer (400, 300);
        button_up ();

        var reply = finish_call (pending);
        assert_cmpint (reply.get_child_value (0).get_int32 (), CompareOperator.EQ, 100);
        assert_cmpint (reply.get_child_value (1).get_int32 (), CompareOperator.EQ, 100);
        assert_cmpint (reply.get_child_value (2).get_int32 (), CompareOperator.EQ, 300);
        assert_cmpint (reply.get_child_value (3).get_int32 (), CompareOperator.EQ, 200);
        assert_false (wm.is_modal ());

        // A click without a drag, and Escape, both give up
        string? error_message;
        pending = begin_call (NAME, PATH, NAME + ".SelectArea");
        wait_for (() => wm.is_modal ());
        click (500, 500);
        finish_call (pending, out error_message);
        assert_true ("cancelled" in error_message);

        pending = begin_call (NAME, PATH, NAME + ".SelectArea");
        wait_for (() => wm.is_modal ());
        press ({ Clutter.Key.Escape });
        finish_call (pending, out error_message);
        assert_true ("cancelled" in error_message);
        assert_false (wm.is_modal ());
    }

    private void test_pick_color () {
        be_the_screenshot_app ();
        var painted = new Clutter.Actor () {
            background_color = Cogl.Color.from_string ("#ff0000"),
            width = 200,
            height = 200
        };
        wm.ui_group.add_child (painted);

        var pending = begin_call (NAME, PATH, NAME + ".PickColor");
        wait_for (() => wm.is_modal ());
        settle ();
        click (50, 50);
        var reply = finish_call (pending);
        var color = reply.get_child_value (0).lookup_value ("color", new VariantType ("(ddd)"));
        double r, g, b;
        color.get ("(ddd)", out r, out g, out b);
        assert_cmpfloat_with_epsilon (r, 1.0, 0.01);
        assert_cmpfloat_with_epsilon (g, 0.0, 0.01);
        assert_cmpfloat_with_epsilon (b, 0.0, 0.01);
        painted.destroy ();

        pending = begin_call (NAME, PATH, NAME + ".PickColor");
        wait_for (() => wm.is_modal ());
        press ({ Clutter.Key.Escape });
        string? error_message;
        finish_call (pending, out error_message);
        assert_true ("cancelled" in error_message);
    }

    private void test_conceal_and_flash () {
        be_the_screenshot_app ();
        var before = wm.ui_group.get_n_children ();
        string? error_message;
        request ("FlashArea", new Variant ("(iiii)", 0, 0, 100, 100), out error_message);
        assert_null (error_message);
        wait_for (() => wm.ui_group.get_n_children () == before);

        var interface_settings = new GLib.Settings ("org.gnome.desktop.interface");
        var font = interface_settings.get_string ("font-name");
        request ("ConcealText", null, out error_message);
        if (error_message == null) {
            // The redacted font is installed: the fonts change and come back
            assert_true ("Redacted" in interface_settings.get_string ("font-name"));
            wait_for (() => interface_settings.get_string ("font-name") == font);
        } else {
            assert_true ("Redacted font is not installed" in error_message);
            assert_cmpstr (interface_settings.get_string ("font-name"), CompareOperator.EQ, font);
        }
    }

    private void test_keys () {
        var bindings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        bindings.set_strv ("screenshot", { "<Super>F1" });
        bindings.set_strv ("window-screenshot", { "<Super>F2" });
        bindings.set_strv ("area-screenshot", { "<Super>F3" });
        bindings.set_strv ("screenshot-clip", { "<Super>F4" });
        bindings.set_strv ("interactive-screenshot", { "<Super>F5" });
        bindings.set_strv ("window-screenshot-clip", { "<Super>F6" });
        bindings.set_strv ("area-screenshot-clip", { "<Super>F7" });
        new GLib.Settings ("io.elementary.desktop.wm.behavior").set_string ("interactive-screenshot-action", "dbus-send shoot");
        shown_window ();

        var sent = notifications.sent;
        press ({ Clutter.Key.Super_L, Clutter.Key.F1 });
        wait_for (() => notifications.sent == sent + 1);
        assert_cmpstr (notifications.last_summary, CompareOperator.EQ, "Screenshot taken");
        assert_cmpstr (notifications.last_body, CompareOperator.EQ, "Screenshot saved to screenshots folder");
        assert_cmpstr (notifications.last_actions[2], CompareOperator.EQ, "show-in-files");

        press ({ Clutter.Key.Super_L, Clutter.Key.F2 });
        wait_for (() => notifications.sent == sent + 2);

        press ({ Clutter.Key.Super_L, Clutter.Key.F4 });
        wait_for (() => notifications.sent == sent + 3);
        assert_cmpstr (notifications.last_body, CompareOperator.EQ, "Screenshot is saved to clipboard");
        press ({ Clutter.Key.Super_L, Clutter.Key.F6 });
        wait_for (() => notifications.sent == sent + 4);

        press ({ Clutter.Key.Super_L, Clutter.Key.F5 });
        wait_for (() => "shoot" in program_log ("dbus-send"));

        foreach (var key in new uint[] { Clutter.Key.F3, Clutter.Key.F7 }) {
            var before = notifications.sent;
            press ({ Clutter.Key.Super_L, key });
            wait_for (() => wm.is_modal ());
            move_pointer (10, 10);
            button_down ();
            move_pointer (100, 100);
            button_up ();
            wait_for (() => notifications.sent == before + 1);
        }

        // Clicking the notification of a saved screenshot opens it, or shows it in the file manager
        var saved = sent + 1;
        notifications.action_invoked (saved, "default");
        wait_for (() => "Screenshot from" in program_log ("test-photos"));
        notifications.action_invoked (saved, "show-in-files");
        wait_for (() => "Screenshot from" in program_log ("test-files"));

        // Once closed, the notification is forgotten
        var opened = program_log ("test-photos");
        notifications.notification_closed (saved, 2);
        settle ();
        notifications.action_invoked (saved, "default");
        settle ();
        assert_cmpstr (program_log ("test-photos"), CompareOperator.EQ, opened);
    }
}
