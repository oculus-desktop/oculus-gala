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
        add_test ("A window that is bigger than its slot makes room for itself", test_larger_minimum_is_learned);
        add_test ("A window that cannot fit is floated", test_window_that_cannot_fit_is_floated);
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
        wait_for (() => is_at (window, x, y, width, height));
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

    private void test_larger_minimum_is_learned () {
        manager.set_enabled (workspace (), true);
        var area = work_area ();

        // The first window cannot be narrower than 800 px, but half the screen is 640
        var wide = open_window (400, 300, 800, 200);
        var other = open_window (400, 300);

        // After a refusal the layout knows the minimum and gives the wide window what it needs
        wait_until_at (wide, area.x, area.y, 800, area.height);
        wait_until_at (other, area.x + 800, area.y, area.width - 800, area.height);
        assert_false (overlap (wide, other));
        assert_true (manager.is_tiled (wide) && manager.is_tiled (other));
    }

    private void test_window_that_cannot_fit_is_floated () {
        manager.set_enabled (workspace (), true);

        var first = open_window (400, 300);
        // Two windows that each need 450 px of height cannot share a 720 px screen with a third in the same column
        var second = open_window (400, 300, 300, 450);
        var third = open_window (400, 300, 300, 450);

        wait_for (() => manager.is_floated (second) || manager.is_floated (third));
        settle ();

        // One of them floated; the others are tiled and do not overlap
        assert_true (manager.is_floated (second) != manager.is_floated (third));

        Meta.Window[] tiled = {};
        foreach (var window in new Meta.Window[] { first, second, third }) {
            if (manager.is_tiled (window)) {
                tiled += window;
            }
        }
        assert_cmpint (tiled.length, CompareOperator.EQ, 2);
        assert_false (overlap (tiled[0], tiled[1]));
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
