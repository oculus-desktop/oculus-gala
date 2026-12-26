/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Which icon a window is minimized into, and how it gets to cover it. */
public class Gala.DockIconsTest : TestCase {
    private DockIcons icons;

    construct {
        add_test ("positions-are-relative-to-the-dock", test_relative);
        add_test ("new-positions-replace-old-ones", test_replace);
        add_test ("no-dock-or-unknown-window", test_unknown);
        add_test ("pivot-and-scale", test_transform);
        add_test ("pivot-and-scale-of-equal-or-empty-sizes", test_transform_edges);
    }

    public override void set_up () {
        icons = new DockIcons ();
    }

    private void test_relative () {
        icons.set_geometries ({ { 7, 10, 20, 48, 48 } });
        Mtk.Rectangle dock = { 300, 900, 600, 100 };

        Mtk.Rectangle target;
        assert_true (icons.get_target (7, dock, null, out target));
        assert_cmpint (target.x, CompareOperator.EQ, 310);
        assert_cmpint (target.y, CompareOperator.EQ, 920);
        assert_cmpint (target.width, CompareOperator.EQ, 48);
        assert_cmpint (target.height, CompareOperator.EQ, 48);

        // Moving the dock moves the icons with it
        dock.x = 0;
        assert_true (icons.get_target (7, dock, null, out target));
        assert_cmpint (target.x, CompareOperator.EQ, 10);
    }

    private void test_replace () {
        icons.set_geometries ({ { 1, 0, 0, 48, 48 }, { 2, 60, 0, 48, 48 } });
        icons.set_geometries ({ { 2, 120, 0, 48, 48 }, { 3, 0, 0, 0, 48 }, { 4, 0, 0, 48, 0 } });
        Mtk.Rectangle dock = { 0, 0, 600, 100 };

        Mtk.Rectangle target;
        assert_false (icons.get_target (1, dock, null, out target));
        assert_true (icons.get_target (2, dock, null, out target));
        assert_cmpint (target.x, CompareOperator.EQ, 120);
        // Empty ones are no icon at all
        assert_false (icons.get_target (3, dock, null, out target));
        assert_false (icons.get_target (4, dock, null, out target));
    }

    private void test_unknown () {
        assert_true (DockIcons.get_default () == DockIcons.get_default ());
        icons.set_geometries ({ { 1, 0, 0, 48, 48 } });

        Mtk.Rectangle target;
        assert_false (icons.get_target (1, null, null, out target));
        assert_false (icons.get_target (2, { 0, 0, 600, 100 }, null, out target));
    }

    private void test_transform () {
        Mtk.Rectangle icon = { 500, 700, 50, 50 };
        float pivot_x, pivot_y;
        double scale_x, scale_y;
        DockIcons.transform_to_icon (icon, 100, 200, 400, 300, out pivot_x, out pivot_y, out scale_x, out scale_y);

        assert_cmpfloat_with_epsilon (scale_x, 0.125, 0.0001);
        assert_cmpfloat_with_epsilon (scale_y, 50.0 / 300, 0.0001);
        // Scaled about the pivot, the corner of the actor lands on the corner of the icon
        assert_cmpfloat_with_epsilon (100 + pivot_x * 400 * (1 - scale_x), 500, 0.01);
        assert_cmpfloat_with_epsilon (200 + pivot_y * 300 * (1 - scale_y), 700, 0.01);
    }

    private void test_transform_edges () {
        Mtk.Rectangle icon = { 500, 700, 50, 50 };
        float pivot_x, pivot_y;
        double scale_x, scale_y;

        DockIcons.transform_to_icon (icon, 100, 200, 50, 50, out pivot_x, out pivot_y, out scale_x, out scale_y);
        assert_cmpfloat (pivot_x, CompareOperator.EQ, 0.5f);
        assert_cmpfloat (pivot_y, CompareOperator.EQ, 0.5f);
        assert_cmpfloat (scale_x, CompareOperator.EQ, 1.0);

        DockIcons.transform_to_icon (icon, 100, 200, 0, 0, out pivot_x, out pivot_y, out scale_x, out scale_y);
        assert_cmpfloat (pivot_x, CompareOperator.EQ, 0.5f);
        assert_cmpfloat (scale_x, CompareOperator.EQ, 0.0);
        assert_cmpfloat (scale_y, CompareOperator.EQ, 0.0);
    }
}
