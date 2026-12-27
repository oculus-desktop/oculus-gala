/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** The titlebar the compositor draws, attached to a real window and used with a virtual pointer. */
public class Gala.ServerTitlebarTest : WindowTestCase {
    private Settings theme;
    private Settings a11y;
    private Settings wm_preferences;
    private Clutter.VirtualInputDevice? mouse = null;

    construct {
        theme = new Settings ("io.elementary.settings-daemon.interface");
        a11y = new Settings ("org.gnome.desktop.a11y.interface");
        wm_preferences = new Settings ("org.gnome.desktop.wm.preferences");
        add_test ("follows the theme and the window", test_themes);
        add_test ("is used with the pointer", test_pointer);
    }

    public override void tear_down () {
        theme.reset ("theme");
        a11y.reset ("high-contrast");
        wm_preferences.reset ("button-layout");
        base.tear_down ();
    }

    private ServerTitlebar attach (Meta.Window window) {
        wait_for (() => window.get_compositor_private () != null && window.get_frame_rect ().width > 0);
        var titlebar = new ServerTitlebar (window);
        titlebar.attach ();
        wait_for (() => titlebar.get_parent () != null && titlebar.width > 0 && titlebar.visible);
        return titlebar;
    }

    private void test_themes () {
        wm_preferences.set_string ("button-layout", "close:minimize,maximize");
        var display = context.get_display ();
        var window = open_window (400, 300);
        var titlebar = attach (window);
        wait_for (() => titlebar.width == window.get_frame_rect ().width);

        foreach (unowned var name in new string[] { "stained-glass", "tokyo", "watson" }) {
            theme.set_string ("theme", name);
            sleep (200);
        }
        a11y.set_boolean ("high-contrast", true);
        sleep (200);
        a11y.reset ("high-contrast");

        theme.set_string ("theme", "stained-glass");
        window.maximize ();
        wait_for (() => window.is_maximized () && titlebar.width == window.get_frame_rect ().width);
        sleep (200);
        window.unmaximize ();
        wait_for (() => !window.is_maximized ());
        window.make_fullscreen ();
        wait_for (() => !titlebar.visible);
        window.unmake_fullscreen ();
        wait_for (() => titlebar.visible);

        titlebar.detach ();
        assert_null (titlebar.get_parent ());
        titlebar.attach ();
        wait_for (() => titlebar.get_parent () != null);
        titlebar.detach ();
        assert_true (display.list_all_windows ().length () == 1);
    }

    private void test_pointer () {
        wm_preferences.set_string ("button-layout", "close:maximize");
        // Mutter takes a changed layout in when it is next idle
        sleep (200);
        var window = open_window (400, 300);
        var titlebar = attach (window);
        sleep (500);

        var frame = window.get_frame_rect ();
        var middle_y = frame.y + ServerTitlebar.HEIGHT / 2;
        var maximize_x = frame.x + frame.width - 19;

        // Hover and click the maximize button, then the restore button it became
        move_pointer (maximize_x, middle_y);
        click (maximize_x, middle_y);
        wait_for (() => window.is_maximized ());
        sleep (500);
        var maximized = window.get_frame_rect ();
        click (maximized.x + maximized.width - 19, maximized.y + ServerTitlebar.HEIGHT / 2);
        wait_for (() => !window.is_maximized ());
        sleep (500);

        // A double click on the bar maximizes too, a right click asks for the window menu
        frame = window.get_frame_rect ();
        middle_y = frame.y + ServerTitlebar.HEIGHT / 2;
        click (frame.x + 100, middle_y, Clutter.Button.SECONDARY);
        click (frame.x + 100, middle_y, Clutter.Button.MIDDLE);
        click (frame.x + 100, middle_y);
        click (frame.x + 100, middle_y);
        wait_for (() => window.is_maximized ());
        window.unmaximize ();
        wait_for (() => !window.is_maximized ());
        sleep (500);

        // The strip outside the right edge resizes
        frame = window.get_frame_rect ();
        move_pointer (frame.x + frame.width + 3, frame.y + frame.height / 2);
        button_down ();
        move_pointer (frame.x + frame.width + 80, frame.y + frame.height / 2);
        button_up ();
        wait_for (() => window.get_frame_rect ().width > frame.width);
        sleep (500);

        // Close, with its own hover colour under Tokyo
        theme.set_string ("theme", "tokyo");
        frame = window.get_frame_rect ();
        move_pointer (frame.x + 19, frame.y + ServerTitlebar.HEIGHT / 2);
        sleep (200);
        click (frame.x + 19, frame.y + ServerTitlebar.HEIGHT / 2);
        sleep (500);
        titlebar.detach ();
    }

    private void move_pointer (double x, double y) {
        if (mouse == null) {
            unowned var seat = stage.get_context ().get_backend ().get_default_seat ();
            mouse = seat.create_virtual_device (Clutter.InputDeviceType.POINTER_DEVICE);
            sleep (100);
        }
        mouse.notify_absolute_motion (get_monotonic_time (), x, y);
        sleep (50);
    }

    private void button_down (uint button = Clutter.Button.PRIMARY) {
        mouse.notify_button (get_monotonic_time (), button, Clutter.ButtonState.PRESSED);
        sleep (50);
    }

    private void button_up (uint button = Clutter.Button.PRIMARY) {
        mouse.notify_button (get_monotonic_time (), button, Clutter.ButtonState.RELEASED);
        sleep (50);
    }

    private void click (double x, double y, uint button = Clutter.Button.PRIMARY) {
        move_pointer (x, y);
        button_down (button);
        button_up (button);
    }

    /** Runs the main loop for a while. */
    private void sleep (uint milliseconds) {
        var done = false;
        Timeout.add (milliseconds, () => {
            done = true;
            return Source.REMOVE;
        });
        wait_for (() => done);
    }
}
