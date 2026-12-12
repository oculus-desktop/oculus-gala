/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

using Gala.Tiling;

/**
 * Auto-tiling with two monitors side by side: each monitor has its own layout, focus and move cross from one to the
 * other, and the monitor names are the ones Settings stores for the dock.
 */
public class Gala.TilingTwoMonitorsTest : WindowTestCase {
    protected override uint monitor_count { get { return 2; } }

    private TilingSettings settings = new TilingSettings () { gap = 0, default_enabled = false };
    private TilingManager? manager = null;

    construct {
        add_test ("Monitors can be found by the connector name Settings stores", test_connectors);
        add_test ("Each monitor tiles its own windows", test_layout_per_monitor);
        add_test ("Focus crosses to the other monitor", test_focus_crosses);
        add_test ("Move sends the window to the other monitor", test_move_crosses);
    }

    public override void set_up () {
        base.set_up ();

        if (manager == null) {
            manager = new TilingManager (context.get_display (), settings);
        }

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

    private Mtk.Rectangle work_area (int monitor) {
        return workspace ().get_work_area_for_monitor (monitor);
    }

    private void wait_until_at (Meta.Window window, int x, int y, int width, int height) {
        wait_for (() => {
            var f = window.get_frame_rect ();
            return f.x == x && f.y == y && f.width == width && f.height == height;
        });
    }

    private void test_connectors () {
        var display = context.get_display ();
        assert_cmpint (display.get_n_monitors (), CompareOperator.EQ, 2);

        unowned var monitor_manager = context.get_backend ().get_monitor_manager ();
        var seen = new Gee.HashSet<int> ();
        foreach (unowned var monitor in monitor_manager.get_monitors ()) {
            var index = monitor_manager.get_monitor_for_connector (monitor.get_connector ());
            assert_true (index >= 0 && index < 2);
            seen.add (index);
        }

        assert_cmpint (seen.size, CompareOperator.EQ, 2);
        assert_cmpint (monitor_manager.get_monitor_for_connector ("not-a-connector"), CompareOperator.LT, 0);
    }

    private void test_layout_per_monitor () {
        manager.set_enabled (workspace (), true);
        var area0 = work_area (0);
        var area1 = work_area (1);

        var first = open_window (400, 300);
        wait_until_at (first, area0.x, area0.y, area0.width, area0.height);

        var second = open_window (400, 300);
        wait_for (() => manager.is_tiled (second));
        second.move_to_monitor (1);

        // Alone on its monitor each fills it, instead of sharing one layout
        wait_until_at (first, area0.x, area0.y, area0.width, area0.height);
        wait_until_at (second, area1.x, area1.y, area1.width, area1.height);
    }

    private void test_focus_crosses () {
        manager.set_enabled (workspace (), true);
        var area0 = work_area (0);
        var area1 = work_area (1);

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_for (() => manager.is_tiled (first) && manager.is_tiled (second));
        second.move_to_monitor (1);
        wait_until_at (second, area1.x, area1.y, area1.width, area1.height);
        wait_until_at (first, area0.x, area0.y, area0.width, area0.height);

        assert_true (manager.focus_direction (first, Direction.RIGHT));
        wait_for (() => context.get_display ().focus_window == second);
        assert_true (manager.focus_direction (second, Direction.LEFT));
        wait_for (() => context.get_display ().focus_window == first);

        // Nothing beyond the last monitor
        assert_false (manager.focus_direction (second, Direction.RIGHT));
    }

    private void test_move_crosses () {
        manager.set_enabled (workspace (), true);
        var area0 = work_area (0);
        var area1 = work_area (1);

        var first = open_window (400, 300);
        var second = open_window (400, 300);
        wait_for (() => manager.is_tiled (first) && manager.is_tiled (second));
        second.move_to_monitor (1);
        wait_until_at (second, area1.x, area1.y, area1.width, area1.height);

        // The first window is sent to the monitor on its right and joins the second one there
        assert_true (manager.move_direction (first, Direction.RIGHT));
        wait_for (() => first.get_monitor () == 1);
        wait_for (() => manager.stack_size (first) >= 1 && manager.is_tiled (first));
        var f = first.get_frame_rect ();
        wait_for (() => {
            var a = first.get_frame_rect ();
            var b = second.get_frame_rect ();
            return a.width == area1.width / 2 && b.width == area1.width / 2 && a.x != b.x;
        });
        assert_true (f.width > 0);
    }
}
