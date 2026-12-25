/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** The multitasking view, the window switcher and the window overview, with real windows. */
public class Gala.ShellOverviewTest : ShellTestCase {
    construct {
        add_test ("multitasking-view-shows-every-window", test_multitasking_view);
        add_test ("clicking-a-thumbnail-focuses-its-window", test_select_window);
        add_test ("closing-from-the-view", test_close_from_view);
        add_test ("dragging-a-window-to-another-workspace", test_drag);
        add_test ("scrolling-and-workspace-backgrounds", test_scroll);
        add_test ("window-switcher", test_switcher);
        add_test ("window-overview", test_window_overview);
    }

    public override void set_up () {
        base.set_up ();
        wait_for_name ("com.oculusdesktop.gala");
        var bindings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        bindings.set_strv ("toggle-multitasking-view", { "<Super>s" });
        bindings.set_strv ("expose-all-windows", { "<Super>e" });
        sleep (100);
    }

    private unowned MultitaskingView view { get { return (MultitaskingView) find_actor (typeof (MultitaskingView)); } }

    private void open_view () {
        press ({ Clutter.Key.Super_L, Clutter.Key.s });
        wait_for (() => view.opened && !view.animating);
        settle ();
    }

    private void wait_closed () {
        wait_for (() => !view.opened && !view.visible);
        settle ();
    }

    /** The thumbnail of the window among those that are on screen. */
    private unowned WindowClone thumbnail (Clutter.Actor root, Meta.Window window) {
        var clones = find_actors (root, typeof (WindowClone));
        for (int i = 0; i < clones.length; i++) {
            if (((WindowClone) clones[i]).window == window) {
                return (WindowClone) clones[i];
            }
        }

        assert_not_reached ();
    }

    private static void center_of (Clutter.Actor actor, out float x, out float y) {
        float width, height;
        actor.get_transformed_position (out x, out y);
        actor.get_transformed_size (out width, out height);
        x += width / 2;
        y += height / 2;
    }

    private void test_multitasking_view () {
        var first = shown_window ();
        var second = shown_window (300, 200);

        open_view ();
        assert_true (wm.is_modal ());
        assert_false (wm.window_group.visible);
        var clones = find_actors (view, typeof (WindowClone));
        assert_cmpint (clones.length, CompareOperator.EQ, 2);

        // Each has its place inside the screen, and the two do not overlap
        unowned var a = thumbnail (view, first);
        unowned var b = thumbnail (view, second);
        assert_true (a.slot != null);
        assert_true (b.slot != null);
        assert_true (a.slot.x + a.slot.width <= b.slot.x || b.slot.x + b.slot.width <= a.slot.x
            || a.slot.y + a.slot.height <= b.slot.y || b.slot.y + b.slot.height <= a.slot.y);

        // A new window joins the view
        open_window (200, 200);
        wait_for (() => find_actors (view, typeof (WindowClone)).length == 3);

        // Arrow keys move the focus between thumbnails, Escape leaves
        press ({ Clutter.Key.Right });
        press ({ Clutter.Key.Left });
        assert_true (view.opened);
        press ({ Clutter.Key.Escape });
        wait_closed ();
        assert_false (wm.is_modal ());
        assert_true (wm.window_group.visible);

        // The same key closes it again
        open_view ();
        press ({ Clutter.Key.Super_L, Clutter.Key.s });
        wait_closed ();
    }

    private void test_select_window () {
        var first = shown_window ();
        var second = shown_window (300, 200);
        assert_true (display.focus_window == second);

        open_view ();
        float x, y;
        center_of (thumbnail (view, first), out x, out y);
        click (x, y);
        wait_closed ();
        assert_true (display.focus_window == first);

        open_view ();
        thumbnail (view, second).grab_key_focus ();
        press ({ Clutter.Key.Return });
        wait_closed ();
    }

    private void test_close_from_view () {
        var first = shown_window ();
        var second = shown_window (300, 200);

        open_view ();
        float x, y;
        center_of (thumbnail (view, second), out x, out y);
        click (x, y, Clutter.Button.MIDDLE);
        wait_for (() => display.list_all_windows ().length () == 1);
        settle ();
        assert_true (view.opened);

        unowned var clone = thumbnail (view, first);
        var close = find_actors (clone, typeof (CloseButton));
        assert_cmpint (close.length, CompareOperator.EQ, 1);
        move_pointer (1, 1);
        float cx, cy;
        center_of (close[0], out cx, out cy);
        click (cx, cy);
        wait_for (() => display.list_all_windows ().length () == 0);
        wait_for (() => find_actors (view, typeof (WindowClone)).length == 0);
        press ({ Clutter.Key.Escape });
        wait_closed ();
    }

    private void test_drag () {
        var first = shown_window ();
        shown_window (300, 200);
        assert_cmpint (first.get_workspace ().index (), CompareOperator.EQ, 0);

        open_view ();
        float x, y;
        center_of (thumbnail (view, first), out x, out y);

        // Dropped where it came from, it stays
        move_pointer (x, y);
        button_down ();
        move_pointer (x + 30, y + 30);
        move_pointer (x + 60, y + 40);
        button_up ();
        settle ();
        assert_cmpint (first.get_workspace ().index (), CompareOperator.EQ, 0);
        assert_true (thumbnail (view, first).visible);

        // Dropped on the empty workspace to the right, it moves there
        move_pointer (x, y);
        button_down ();
        move_pointer (x + 40, y);
        move_pointer (700, 400);
        move_pointer (1250, 400);
        button_up ();
        wait_for (() => first.get_workspace ().index () == 1);
        assert_cmpint (workspaces.n_workspaces, CompareOperator.EQ, 3);
        press ({ Clutter.Key.Escape });
        wait_closed ();
    }

    private void test_scroll () {
        shown_window ();
        wait_for (() => workspaces.n_workspaces == 2);

        open_view ();
        move_pointer (640, 360);
        scroll (Clutter.ScrollDirection.DOWN);
        wait_for (() => active_workspace == 1);
        scroll (Clutter.ScrollDirection.UP);
        wait_for (() => active_workspace == 0);

        // A click on the neighbouring workspace's background goes there, one on the active one closes the view
        click (1260, 300);
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        assert_true (view.opened);
        click (640, 300);
        wait_closed ();
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
    }

    private WindowSwitcher switcher () {
        return (WindowSwitcher) find_actor (typeof (WindowSwitcher));
    }

    private void test_switcher () {
        var mutter = new GLib.Settings ("org.gnome.desktop.wm.keybindings");
        mutter.set_strv ("switch-windows", { "<Alt>Tab" });
        mutter.set_strv ("switch-windows-backward", { "<Shift><Alt>Tab" });
        mutter.set_strv ("switch-group", { "<Alt>grave" });

        // Alt+Escape would otherwise be mutter's own way of cycling through windows
        mutter.set_strv ("cycle-windows", {});

        var first = shown_window ();
        var second = shown_window (300, 200);
        var third = shown_window (200, 200);
        var view = switcher ();

        // Alt held: the switcher stays, on the window used before this one
        key_down (Clutter.Key.Alt_L);
        key_down (Clutter.Key.Tab);
        key_up (Clutter.Key.Tab);
        settle ();
        assert_true (view.opened);
        assert_true (wm.is_modal ());
        assert_cmpint (find_actors (view, typeof (WindowSwitcherIcon)).length, CompareOperator.EQ, 3);
        key_up (Clutter.Key.Alt_L);
        settle ();
        assert_false (view.opened);
        assert_true (display.focus_window == second);

        // Further presses move on, the arrows too, and Escape leaves the focus where it was
        key_down (Clutter.Key.Alt_L);
        key_down (Clutter.Key.Tab);
        key_up (Clutter.Key.Tab);
        key_down (Clutter.Key.Tab);
        key_up (Clutter.Key.Tab);
        press ({ Clutter.Key.Right });
        press ({ Clutter.Key.Left });
        key_down (Clutter.Key.Escape);
        key_up (Clutter.Key.Escape);
        key_up (Clutter.Key.Alt_L);
        settle ();
        assert_false (view.opened);
        assert_true (display.focus_window == second);

        // Backwards with Shift
        key_down (Clutter.Key.Alt_L);
        key_down (Clutter.Key.Shift_L);
        key_down (Clutter.Key.Tab);
        key_up (Clutter.Key.Tab);
        key_up (Clutter.Key.Shift_L);
        key_up (Clutter.Key.Alt_L);
        settle ();
        assert_true (display.focus_window == first);

        // A click on an icon picks it, whichever window had the focus
        key_down (Clutter.Key.Alt_L);
        key_down (Clutter.Key.Tab);
        key_up (Clutter.Key.Tab);
        settle ();
        var icons = find_actors (view, typeof (WindowSwitcherIcon));
        for (int i = 0; i < icons.length; i++) {
            if (((WindowSwitcherIcon) icons[i]).window == third) {
                float x, y;
                center_of (icons[i], out x, out y);
                move_pointer (x + 1, y);
                click (x, y);
            }
        }

        key_up (Clutter.Key.Alt_L);
        settle ();
        assert_true (display.focus_window == third);

        // The windows of the current application only
        key_down (Clutter.Key.Alt_L);
        key_down (Clutter.Key.grave);
        key_up (Clutter.Key.grave);
        settle ();
        assert_true (view.opened);
        key_up (Clutter.Key.Alt_L);
        settle ();
        assert_false (view.opened);
    }

    private void test_window_overview () {
        var first = shown_window ();
        var second = shown_window (300, 200);
        unowned var overview = find_actor (typeof (WindowOverview));

        press ({ Clutter.Key.Super_L, Clutter.Key.e });
        wait_for (() => overview.visible);
        settle ();
        assert_true (wm.is_modal ());
        assert_cmpint (find_actors (overview, typeof (WindowClone)).length, CompareOperator.EQ, 2);

        float x, y;
        center_of (thumbnail (overview, first), out x, out y);
        click (x, y);
        wait_for (() => !overview.visible);
        assert_false (wm.is_modal ());
        settle ();
        assert_true (display.focus_window == first);
        assert_true (((Clutter.Actor) second.get_compositor_private ()).visible);

        press ({ Clutter.Key.Super_L, Clutter.Key.e });
        wait_for (() => overview.visible);
        press ({ Clutter.Key.Escape });
        wait_for (() => !overview.visible);

        // Closing the last window it shows closes it
        press ({ Clutter.Key.Super_L, Clutter.Key.e });
        wait_for (() => overview.visible);
        first.@delete (display.get_current_time ());
        second.@delete (display.get_current_time ());
        wait_for (() => !overview.visible);
        assert_false (wm.is_modal ());

        // With no window it does not open at all
        press ({ Clutter.Key.Super_L, Clutter.Key.e });
        assert_false (overview.visible);
    }
}
