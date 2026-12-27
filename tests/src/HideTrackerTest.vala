/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

public class Gala.HideTrackerTest : WindowTestCase {
    construct {
        add_test ("many-moves-are-worked-out-once", test_coalesced);
    }

    private void test_coalesced () {
        var window = open_window (400, 300);
        wait_for (() => window.get_frame_rect ().width > 0);

        var computed = 0;
        var tracker = new WorkspaceHideTracker (context.get_display (), (workspace) => {
            computed++;
            return false;
        });
        computed = 0;

        var frame = window.get_frame_rect ();
        for (int i = 1; i <= 20; i++) {
            window.move_frame (true, frame.x + i, frame.y + i);
        }

        // Nothing until the frame is drawn, then once
        assert_cmpint (computed, CompareOperator.EQ, 0);
        wait_for (() => computed > 0);
        assert_cmpint (computed, CompareOperator.EQ, 1);
        assert_nonnull (tracker);
    }
}
