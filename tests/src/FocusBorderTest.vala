/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** The accent border of the focused window, on real windows. */
public class Gala.FocusBorderTest : WindowTestCase {
    private Settings theme;

    construct {
        theme = new Settings ("io.elementary.settings-daemon.interface");
        add_test ("follows the focused window under Tokyo", test_follows_focus);
        add_test ("the screen's corners are square under Tokyo", test_screen_corners);
        add_test ("a blur taken off its actor ignores a change of theme", test_detached_blur);
    }

    public override void tear_down () {
        theme.reset ("theme");
        base.tear_down ();
    }

    private void test_follows_focus () {
        var display = context.get_display ();
        var border = new FocusBorder (display);
        var first = open_shown (400, 300);
        first.activate (display.get_current_time ());
        wait_for (() => display.focus_window == first);
        assert_null (border.window);

        theme.set_string ("theme", "tokyo");
        wait_for (() => border.window == first);
        var actor = (Meta.WindowActor) first.get_compositor_private ();
        wait_for (() => outline_of (actor) != null && outline_of (actor).width > 0);
        var frame = first.get_frame_rect ();
        assert_cmpfloat (outline_of (actor).width, CompareOperator.EQ, frame.width + 2 * FocusBorder.THICKNESS);
        assert_true (FocusBorder.wants_border (first));

        // Maximized, there is no room outside the window
        first.maximize ();
        wait_for (() => first.is_maximized ()
            && outline_of (actor).width == first.get_frame_rect ().width);

        first.make_fullscreen ();
        wait_for (() => !outline_of (actor).visible);
        assert_false (FocusBorder.wants_border (first));
        first.unmake_fullscreen ();
        first.unmaximize ();
        wait_for (() => outline_of (actor).visible);

        var second = open_shown (300, 200);
        second.activate (display.get_current_time ());
        wait_for (() => border.window == second);
        wait_for (() => outline_of (actor) == null);

        theme.set_string ("theme", "watson");
        wait_for (() => border.window == null);
    }

    private void test_detached_blur () {
        var actor = new Clutter.Actor () { width = 100, height = 100 };
        stage.add_child (actor);
        var effect = new BackgroundBlurEffect (18, 9, 1.0f);
        var style = Drawing.StyleManager.get_instance ();

        actor.add_effect (effect);
        actor.remove_effect (effect);
        theme.set_string ("theme", "tokyo");
        wait_for (() => style.theme == Drawing.Theme.TOKYO);

        actor.add_effect (effect);
        theme.set_string ("theme", "watson");
        wait_for (() => style.theme == Drawing.Theme.WATSON);
        actor.destroy ();
    }

    /** A window that is on screen, and so in the stack that activating it raises it in. */
    private Meta.Window open_shown (int width, int height) {
        var window = open_window (width, height);
        wait_for (() => window.get_compositor_private () != null && window.get_frame_rect ().width > 0);
        return window;
    }

    private void test_screen_corners () {
        var display = context.get_display ();
        var background = new BackgroundManager (display, 0);
        stage.add_child (background);
        wait_for (() => background.get_n_children () == 1);

        unowned var actor = (Meta.BackgroundActor) background.get_first_child ();
        unowned var content = (Meta.BackgroundContent) actor.content;
        theme.set_string ("theme", "tokyo");
        wait_for (() => content.rounded_clip_radius == 0);
        theme.set_string ("theme", "watson");
        wait_for (() => content.rounded_clip_radius > 0);
        background.destroy ();
    }

    private static unowned WindowOutline? outline_of (Meta.WindowActor actor) {
        for (unowned var child = actor.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child is WindowOutline) {
                return (WindowOutline) child;
            }
        }
        return null;
    }
}
