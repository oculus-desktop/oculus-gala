/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

public class Gala.ShellStartTest : ShellTestCase {
    construct {
        add_test ("builds-the-stage", () => {
            assert_true (wm.ui_group.get_parent () == stage);
            assert_true (wm.window_group.get_parent () == wm.ui_group);
            wait_for (() => false || true);
        });
    }
}
