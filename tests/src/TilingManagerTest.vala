/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

using Gala.Tiling;

/**
 * Auto-tiling with real windows (docs/adr/0018-gala-auto-tiling.md): a client opens, the manager puts it in its
 * slot, and the checks look at where Mutter really put the window.
 *
 * One manager serves the whole run, because it stays connected to the display for as long as the display lives.
 * Every test starts and ends with no windows, and sets what it needs.
 */
public class Gala.TilingManagerTest : WindowTestCase {
    private const int SETTLE_MS = 600;

    private TilingSettings settings = new TilingSettings () { gap = 0, default_enabled = false };
    private TilingManager? manager = null;

    construct {
        add_test ("A workspace that is not tiled leaves windows alone", test_disabled_leaves_windows);
        add_test ("Two windows share the screen side by side", test_two_windows_split);
        add_test ("Closing a window gives its space to the other", test_close_gives_space_back);
        add_test ("Turning tiling on tiles windows that are already open", test_toggle_on_tiles_existing);
        add_test ("A floated window is left where it is", test_float_toggle);
        add_test ("A window that is already placed slides to its new slot", test_slides);
        add_test ("A game registered with GameMode is left floating", test_game_is_floated);
        add_test ("A window that is bigger than its slot makes room for itself", test_larger_minimum_is_learned);
        add_test ("A window that cannot fit joins a stack", test_window_that_cannot_fit_is_stacked);
        add_test ("A stack can be made, cycled and undone", test_stack_toggle_and_cycle);
        add_test ("Move swaps a window with its neighbour", test_move_swaps);
        add_test ("Resize moves the split between two windows", test_resize);
        add_test ("Focus goes to the window in that direction", test_focus_direction);
        add_test ("The DBus object follows the active workspace", test_dbus_enabled);
        add_test ("Dropping a dragged window on another tile swaps them", test_drag_swap);
        add_test ("Dropping near an edge splits that side", test_drag_split);
        add_test ("Dragging an edge moves the split", test_drag_resize);
        add_test ("Nothing moves while tiling is suspended", test_suspended);
        add_test ("A gap goes between windows and around them", test_gap);
    }

    public override void set_up () {
        base.set_up ();

        if (manager == null) {
            manager = new TilingManager (context.get_display (), settings);
        }

        settings.gap = 0;
        manager.suspended = false;
        manager.set_enabled (workspace (), false);
    }

    public override void tear_down () {
        manager.set_enabled (workspace (), false);
        base.tear_down ();
    }

    private Meta.Workspace workspace () {
        return context.get_display ().get_workspace_manager ().get_active_workspace ();
    }

    private Mtk.Rectangle work_area () {
        return workspace ().get_work_area_for_monitor (0);
    }

    /** Lets events and the manager's own timers run for a while. */
    private void settle (uint milliseconds = SETTLE_MS) {
        Timeout.add (milliseconds, () => {
            quit_main_loop ();
            return Source.REMOVE;
        });
        run_main_loop ();
    }

    private static bool is_at (Meta.Window window, int x, int y, int width, int height) {
        var f = window.get_frame_rect ();
        return f.x == x && f.y == y && f.width == width && f.height == height;
    }

    private void wait_until_at (Meta.Window window, int x, int y, int width, int height) {
        bool gave_up = false;
        var give_up = Timeout.add_seconds (10, () => {
            gave_up = true;
            return Source.REMOVE;
        });
        wait_for (() => is_at (window, x, y, width, height) || gave_up);
        if (!gave_up) {
            Source.remove (give_up);
        }
        assert_true (is_at (window, x, y, width, height));
    }

    private static bool overlap (Meta.Window a, Meta.Window b) {
        var fa = a.get_frame_rect ();
        var fb = b.get_frame_rect ();
        return fa.x < fb.x + fb.width && fb.x < fa.x + fa.width && fa.y < fb.y + fb.height && fb.y < fa.y + fa.height;
    }

    private void test_disabled_leaves_windows () {
        var window = open_window (400, 300);
        wait_for (() => window.get_frame_rect ().width > 0);
        var before = window.get_frame_rect ();

        settle ();

        var after = window.get_frame_rect ();
        assert_true (after.x == before.x && after.y == before.y && after.width == before.width && after.height == before.height);
        assert_false (manager.is_tiled (window));
    }

    private void test_two_windows_split () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width, area.height);

        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
        wait_until_at (second, area.x + area.width / 2, area.y, area.width - area.width / 2, area.height);

        assert_true (manager.is_tiled (first) && manager.is_tiled (second));
        assert_false (overlap (first, second));
    }

    private void test_close_gives_space_back () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        clients[clients.length - 1].force_exit ();
        wait_until_at (first, area.x, area.y, area.width, area.height);
        assert_true (second != null);
    }

    private void test_toggle_on_tiles_existing () {
        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_for (() => first.get_frame_rect ().width > 0 && second.get_frame_rect ().width > 0);

        var area = work_area ();
        manager.set_enabled (workspace (), true);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
        wait_until_at (second, area.x + area.width / 2, area.y, area.width - area.width / 2, area.height);

        // Turning it off again leaves the windows where they are and out of the layout
        manager.set_enabled (workspace (), false);
        settle ();
        assert_false (manager.is_tiled (first) || manager.is_tiled (second));
        assert_true (is_at (first, area.x, area.y, area.width / 2, area.height));
    }

    private void test_float_toggle () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        manager.toggle_floating (second);
        // The first window takes the whole screen; the floated one is not touched
        wait_until_at (first, area.x, area.y, area.width, area.height);
        assert_true (manager.is_floated (second));
        assert_false (manager.is_tiled (second));

        manager.toggle_floating (second);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
        assert_true (manager.is_tiled (second));
    }

    private void test_slides () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
        wait_until_at (second, area.x + area.width / 2, area.y, area.width / 2, area.height);
        var actor = (Clutter.Actor) second.get_compositor_private ();

        // Closing the first window moves the second one from the right half to the whole screen: its picture
        // starts where it was and eases to the left
        var slid = false;
        var id = actor.notify["translation-x"].connect (() => slid = slid || actor.translation_x > 0);
        clients[clients.length - 2].force_exit ();
        wait_until_at (second, area.x, area.y, area.width, area.height);
        wait_for (() => slid);
        actor.disconnect (id);

        // And it ends up at rest
        wait_for (() => actor.translation_x == 0 && actor.translation_y == 0);
    }

    private void test_game_is_floated () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
        assert_true (manager.is_tiled (second));

        // Registering the second window's process floats it and the other one takes the whole screen
        unowned var game_mode = GameMode.get_default ();
        game_mode.set_games ({ (int) second.get_pid () });
        wait_for (() => !manager.is_tiled (second));
        wait_until_at (first, area.x, area.y, area.width, area.height);

        // When the game exits the window is tiled again
        game_mode.set_games ({});
        wait_for (() => manager.is_tiled (second));
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
    }

    private void test_larger_minimum_is_learned () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        // The first window cannot be narrower than 800 px, but half the screen is 640
        var wide = open_window (400, 300, 800, 200);
        var other = open_window (400, 300);

        // After a refusal the layout knows the minimum and gives the wide window what it needs
        wait_for (() => wide.get_frame_rect ().width == 800 || manager.is_floated (wide));
        wait_until_at (wide, area.x, area.y, 800, area.height);
        wait_until_at (other, area.x + 800, area.y, area.width - 800, area.height);
        assert_false (overlap (wide, other));
        assert_true (manager.is_tiled (wide) && manager.is_tiled (other));
    }

    private void test_window_that_cannot_fit_is_stacked () {
        manager.set_enabled (workspace (), true);

        // Each of these needs 700x450: two cannot share the 1280x720 screen side by side (1400 wide) or one above
        // the other (900 tall), so after the sizes have been learned all three must end up in one stack
        var first = open_window (400, 300, 700, 450);
        var second = open_window (400, 300, 700, 450);
        var third = open_window (400, 300, 700, 450);

        wait_for (() => manager.stack_size (first) == 3 && manager.stack_size (second) == 3
            && manager.stack_size (third) == 3);

        foreach (var window in new Meta.Window[] { first, second, third }) {
            assert_true (manager.is_tiled (window));
            assert_false (manager.is_floated (window));
        }

        // Only the top tab is in front; all three share the same place
        int active = 0;
        foreach (var window in new Meta.Window[] { first, second, third }) {
            if (manager.is_active_in_stack (window)) {
                active++;
            }
        }
        assert_cmpint (active, CompareOperator.EQ, 1);
    }

    private void test_stack_toggle_and_cycle () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        // Stacking puts both in the left or right slot, whichever the first one has
        assert_true (manager.toggle_stack (second));
        wait_until_at (second, area.x, area.y, area.width, area.height);
        assert_cmpint (manager.stack_size (first), CompareOperator.EQ, 2);
        assert_true (is_at (first, area.x, area.y, area.width, area.height));

        // Exactly one of them is the visible tab, and cycling swaps which
        bool first_was_active = manager.is_active_in_stack (first);
        assert_true (first_was_active != manager.is_active_in_stack (second));
        assert_true (manager.cycle_stack (first, 1));
        settle ();
        assert_true (manager.is_active_in_stack (first) != first_was_active);

        // Unstacking gives each its own half again
        assert_true (manager.toggle_stack (first));
        // The window that leaves the stack gets the new slot, so which half is whose is up to the layout
        wait_for (() => manager.stack_size (first) == 1 && !overlap (first, second)
            && first.get_frame_rect ().width == area.width / 2 && second.get_frame_rect ().width == area.width / 2);
        assert_cmpint (manager.stack_size (second), CompareOperator.EQ, 1);
    }

    private void test_move_swaps () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);
        wait_until_at (second, area.x + area.width / 2, area.y, area.width - area.width / 2, area.height);

        assert_true (manager.move_direction (first, Direction.RIGHT));
        wait_until_at (first, area.x + area.width / 2, area.y, area.width - area.width / 2, area.height);
        wait_until_at (second, area.x, area.y, area.width / 2, area.height);

        // Nothing further right and no other monitor: nothing to do
        assert_false (manager.move_direction (first, Direction.RIGHT));
    }

    private void test_resize () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        assert_true (manager.resize_direction (first, Direction.RIGHT, 100));
        wait_until_at (first, area.x, area.y, area.width / 2 + 100, area.height);
        wait_until_at (second, area.x + area.width / 2 + 100, area.y, area.width - area.width / 2 - 100, area.height);

        // At the right edge the same key moves the window's left edge inwards
        assert_true (manager.resize_direction (second, Direction.RIGHT, 100));
        wait_until_at (second, area.x + area.width / 2 + 200, area.y, area.width - area.width / 2 - 200, area.height);

        // A single window has no edge to move
        manager.set_enabled (workspace (), false);
        assert_false (manager.resize_direction (first, Direction.RIGHT));
    }

    private void test_focus_direction () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        assert_true (manager.focus_direction (first, Direction.RIGHT));
        wait_for (() => context.get_display ().focus_window == second);
        assert_true (manager.focus_direction (second, Direction.LEFT));
        wait_for (() => context.get_display ().focus_window == first);

        // Nothing above and no other monitor
        assert_false (manager.focus_direction (first, Direction.UP));
    }

    private void test_dbus_enabled () {
        var dbus = new TilingDBus (manager);
        int changes = 0;
        dbus.notify["enabled"].connect (() => changes++);

        assert_false (dbus.enabled);
        dbus.toggle ();
        assert_true (dbus.enabled);
        assert_true (manager.is_enabled (workspace ()));
        assert_cmpint (changes, CompareOperator.EQ, 1);

        dbus.set_enabled (true);
        assert_cmpint (changes, CompareOperator.EQ, 1);

        dbus.set_enabled (false);
        assert_false (dbus.enabled);
        assert_cmpint (changes, CompareOperator.EQ, 2);
    }

    private void test_drag_swap () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        // The user drags the first window about; the manager leaves it alone until the drop
        manager.begin_drag (first, Meta.GrabOp.MOVING);
        first.move_frame (false, 300, 200);
        manager.finish_drag (first, Meta.GrabOp.MOVING, second);
        wait_until_at (first, area.x + area.width / 2, area.y, area.width - area.width / 2, area.height);
        wait_until_at (second, area.x, area.y, area.width / 2, area.height);

        // Dropped on nothing: back where it was
        manager.begin_drag (first, Meta.GrabOp.MOVING);
        first.move_frame (false, 100, 100);
        manager.finish_drag (first, Meta.GrabOp.MOVING, null);
        wait_until_at (first, area.x + area.width / 2, area.y, area.width - area.width / 2, area.height);
    }

    private void test_drag_split () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        var third = open_window (400, 300);
        wait_for (() => manager.is_tiled (first) && manager.is_tiled (second) && manager.is_tiled (third));
        settle (1000);

        // Whatever the arrangement, dropping the third on the top edge of the first puts it above the first
        manager.begin_drag (third, Meta.GrabOp.MOVING);
        manager.finish_drag (third, Meta.GrabOp.MOVING, first, DropZone.UP);
        wait_for (() => third.get_frame_rect ().y < first.get_frame_rect ().y
            && third.get_frame_rect ().x == first.get_frame_rect ().x
            && third.get_frame_rect ().width == first.get_frame_rect ().width);
        assert_false (overlap (first, third));
        assert_false (overlap (second, third));
        assert_false (overlap (first, second));
    }

    private void test_drag_resize () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_until_at (first, area.x, area.y, area.width / 2, area.height);

        // The right edge of the first window is dragged 100 px to the right
        manager.begin_drag (first, Meta.GrabOp.RESIZING_E);
        first.move_resize_frame (false, area.x, area.y, area.width / 2 + 100, area.height);
        settle (300);
        manager.finish_drag (first, Meta.GrabOp.RESIZING_E, null);
        wait_until_at (first, area.x, area.y, area.width / 2 + 100, area.height);
        wait_until_at (second, area.x + area.width / 2 + 100, area.y, area.width - area.width / 2 - 100, area.height);
    }

    private void test_suspended () {
        manager.suspended = true;
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var window = open_window (400, 300);
        wait_for (() => window.get_frame_rect ().width > 0);
        var before = window.get_frame_rect ();

        settle ();
        assert_true (is_at (window, before.x, before.y, before.width, before.height));

        manager.suspended = false;
        wait_until_at (window, area.x, area.y, area.width, area.height);
    }

    private void test_gap () {
        settings.gap = 10;
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        var first = open_window (400, 300);
        wait_until_at (first, area.x + 10, area.y + 10, area.width - 20, area.height - 20);

        var second = open_window (400, 300);
        // 1260 wide minus one 10 px gap leaves 1250 to share
        wait_until_at (first, area.x + 10, area.y + 10, 625, area.height - 20);
        wait_until_at (second, area.x + 10 + 625 + 10, area.y + 10, 625, area.height - 20);
    }
}
