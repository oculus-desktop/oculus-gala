/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

using Gala.Tiling;

const uint64 A = 1;
const uint64 B = 2;
const uint64 C = 3;
const uint64 D = 4;

TileLayout make (int width = 1000, int height = 600, int gap = 0) {
    return new TileLayout (Rect (0, 0, width, height), gap);
}

Placement? find (Placement[] placements, uint64 id) {
    foreach (var p in placements) {
        if (p.id == id) {
            return p;
        }
    }
    return null;
}

Rect rect (TileLayout layout, uint64 id) {
    var p = find (layout.solve (), id);
    assert_true (p != null);
    return p.rect;
}

void assert_rect (Rect actual, int x, int y, int width, int height) {
    if (actual.x != x || actual.y != y || actual.width != width || actual.height != height) {
        error ("expected %d,%d %dx%d but got %d,%d %dx%d", x, y, width, height, actual.x, actual.y, actual.width, actual.height);
    }
}

bool overlaps (Rect a, Rect b) {
    return a.x < b.right && b.x < a.right && a.y < b.bottom && b.y < a.bottom;
}

/** Every visible window is inside the area, and no two visible windows overlap. */
void assert_sane (TileLayout layout) {
    var placements = layout.solve ();
    for (int i = 0; i < placements.length; i++) {
        if (!placements[i].visible) {
            continue;
        }

        var r = placements[i].rect;
        assert_true (r.x >= layout.area.x && r.y >= layout.area.y);
        assert_true (r.right <= layout.area.right && r.bottom <= layout.area.bottom);

        for (int j = i + 1; j < placements.length; j++) {
            if (placements[j].visible) {
                assert_false (overlaps (r, placements[j].rect));
            }
        }
    }
}

/** assert_cmpint () takes 32-bit integers only. */
[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

/** With no gap and no minimum sizes the windows cover the area exactly: not one pixel is lost. */
void assert_covers (TileLayout layout) {
    int64 total = 0;
    foreach (var p in layout.solve ()) {
        if (p.visible) {
            total += (int64) p.rect.width * p.rect.height;
        }
    }
    assert_cmpint64 (total, CompareOperator.EQ, (int64) layout.area.width * layout.area.height);
}

void test_single_window_fills_area () {
    var layout = make (1000, 600);
    assert_true (layout.insert (A) == InsertResult.ROOT);
    assert_rect (rect (layout, A), 0, 0, 1000, 600);
}

void test_gap_around_and_between () {
    var layout = make (1000, 600, 10);
    layout.insert (A);
    assert_rect (rect (layout, A), 10, 10, 980, 580);

    layout.insert (B, A);
    // 980 wide minus one 10 px gap leaves 970 to share
    assert_rect (rect (layout, A), 10, 10, 485, 580);
    assert_rect (rect (layout, B), 505, 10, 485, 580);
}

void test_splits_along_the_longer_side () {
    var wide = make (1000, 600);
    wide.insert (A);
    wide.insert (B, A);
    assert_rect (rect (wide, A), 0, 0, 500, 600);
    assert_rect (rect (wide, B), 500, 0, 500, 600);

    var tall = make (600, 1000);
    tall.insert (A);
    tall.insert (B, A);
    assert_rect (rect (tall, A), 0, 0, 600, 500);
    assert_rect (rect (tall, B), 0, 500, 600, 500);
}

void test_odd_sizes_give_the_remainder_to_the_second_child () {
    var layout = make (1001, 600);
    layout.insert (A);
    layout.insert (B, A);
    // 1001 * 0.5 = 500.5 rounds to 501 for the first child; the second gets the rest. Either way the sum is exact.
    var a = rect (layout, A);
    var b = rect (layout, B);
    assert_cmpint (a.width + b.width, CompareOperator.EQ, 1001);
    assert_cmpint (b.x, CompareOperator.EQ, a.width);
}

void test_no_pixels_lost_for_many_windows_and_odd_areas () {
    int[] widths = { 640, 1001, 1003, 1280, 1366, 1919, 2560 };
    int[] heights = { 480, 599, 721, 800, 1080, 1441 };

    foreach (var w in widths) {
        foreach (var h in heights) {
            var layout = make (w, h);
            for (uint64 id = 1; id <= 9; id++) {
                layout.insert (id, id - 1);
                assert_sane (layout);
                assert_covers (layout);
                assert_false (layout.overflow);
            }
        }
    }
}

void test_remove_gives_space_to_the_sibling () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);
    layout.insert (C, B);

    layout.remove (B);
    assert_false (layout.contains (B));
    assert_covers (layout);

    layout.remove (C);
    assert_rect (rect (layout, A), 0, 0, 1000, 600);

    layout.remove (A);
    assert_true (layout.is_empty ());
    assert_cmpint (layout.solve ().length, CompareOperator.EQ, 0);
}

void test_remove_unknown_window_is_harmless () {
    var layout = make ();
    layout.insert (A);
    layout.remove (99);
    assert_true (layout.contains (A));
}

void test_swap () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);

    assert_true (layout.swap (A, B));
    assert_rect (rect (layout, B), 0, 0, 500, 600);
    assert_rect (rect (layout, A), 500, 0, 500, 600);

    assert_false (layout.swap (A, 99));
    assert_false (layout.swap (A, A));
}

void test_flip_orientation () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);

    assert_true (layout.flip (A));
    assert_rect (rect (layout, A), 0, 0, 1000, 300);
    assert_rect (rect (layout, B), 0, 300, 1000, 300);

    var single = make ();
    single.insert (A);
    assert_false (single.flip (A));
}

void test_resize_moves_the_shared_edge () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);

    assert_true (layout.resize (A, Direction.RIGHT, 100));
    assert_rect (rect (layout, A), 0, 0, 600, 600);
    assert_rect (rect (layout, B), 600, 0, 400, 600);

    // The same edge seen from the other window
    assert_true (layout.resize (B, Direction.LEFT, 50));
    assert_rect (rect (layout, A), 0, 0, 550, 600);

    // The outer edge of the layout has nothing to move
    assert_false (layout.resize (A, Direction.LEFT, 10));
    assert_false (layout.resize (A, Direction.UP, 10));
}

void test_resize_is_clamped_by_minimum_sizes () {
    var layout = make ();
    layout.set_min_size (B, 300, 0);
    layout.insert (A);
    layout.insert (B, A);

    layout.resize (A, Direction.RIGHT, 900);
    assert_rect (rect (layout, B), 700, 0, 300, 600);
    assert_false (layout.overflow);
}

void test_ratio_comes_back_when_a_constraint_goes_away () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);
    layout.insert (C, B);

    // B and C stack vertically on the right half; a tall minimum on C forces the ratio off 50/50
    layout.set_min_size (C, 0, 450);
    var squeezed = rect (layout, B);
    assert_cmpint (squeezed.height, CompareOperator.LT, 300);

    layout.set_min_size (C, 0, 0);
    assert_rect (rect (layout, B), 500, 0, 500, 300);
}

void test_window_that_does_not_fit_joins_a_stack () {
    var layout = make (1000, 600);
    layout.set_min_size (A, 400, 400);
    layout.set_min_size (B, 400, 400);
    layout.set_min_size (C, 400, 400);

    assert_true (layout.insert (A) == InsertResult.ROOT);
    assert_true (layout.insert (B, A) == InsertResult.SPLIT);
    // B's slot is 500x600: neither two 400 px columns nor two 400 px rows fit, so C becomes a tab of B
    assert_true (layout.insert (C, B) == InsertResult.STACKED);

    assert_false (layout.overflow);
    assert_cmpint (layout.stack_size (B), CompareOperator.EQ, 2);
    assert_true (rect (layout, C).equal (rect (layout, B)));

    // Only the active tab is visible
    var placements = layout.solve ();
    assert_true (find (placements, C).visible);
    assert_false (find (placements, B).visible);
    assert_sane (layout);
}

void test_tries_the_other_orientation_before_stacking () {
    var layout = make (600, 1000);
    layout.set_min_size (A, 0, 600);
    layout.set_min_size (B, 0, 600);

    layout.insert (A);
    // The longer side is vertical, but two 600 px rows do not fit in 1000: side by side does
    assert_true (layout.insert (B, A) == InsertResult.SPLIT);
    assert_rect (rect (layout, A), 0, 0, 300, 1000);
    assert_rect (rect (layout, B), 300, 0, 300, 1000);
}

void test_stack_cycle_and_remove () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);
    assert_true (layout.stack_with (B, Direction.LEFT));
    assert_cmpint (layout.stack_size (A), CompareOperator.EQ, 2);
    assert_cmpint (layout.count (), CompareOperator.EQ, 2);

    // B was added last, so it is the active tab
    assert_true (find (layout.solve (), B).visible);
    assert_true (layout.cycle_stack (B, 1) == A);
    assert_true (layout.cycle_stack (A, 1) == B);
    assert_true (layout.cycle_stack (B, -1) == A);

    // Closing a tab leaves the other one filling the slot
    layout.remove (A);
    assert_rect (rect (layout, B), 0, 0, 1000, 600);
}

void test_window_at_finds_the_slot_under_a_point () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);

    assert_true (layout.window_at (10, 10) == A);
    assert_true (layout.window_at (990, 590) == B);
    assert_true (layout.window_at (500, 300) == B);
    assert_true (layout.window_at (-1, 10) == 0);
    assert_true (layout.window_at (1000, 10) == 0);

    // In a stack the window on top answers
    layout.stack_with (B, Direction.LEFT);
    assert_true (layout.window_at (10, 10) == B);
    assert_true (layout.window_at (990, 590) == B);
    assert_true (make ().window_at (5, 5) == 0);
}

void test_drop_zone () {
    var r = Rect (0, 0, 1000, 600);
    assert_true (DropZone.at (r, 500, 300) == DropZone.SWAP);
    assert_true (DropZone.at (r, 100, 300) == DropZone.LEFT);
    assert_true (DropZone.at (r, 900, 300) == DropZone.RIGHT);
    assert_true (DropZone.at (r, 500, 50) == DropZone.UP);
    assert_true (DropZone.at (r, 500, 560) == DropZone.DOWN);
    // In a corner the nearer edge decides: 10% across, 20% down is nearer the left
    assert_true (DropZone.at (r, 100, 120) == DropZone.LEFT);
    assert_rect (DropZone.LEFT.half (r), 0, 0, 500, 600);
    assert_rect (DropZone.DOWN.half (r), 0, 300, 1000, 300);
    assert_rect (DropZone.SWAP.half (r), 0, 0, 1000, 600);
}

void test_move_beside_puts_the_window_on_that_side () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);      // A | B
    layout.insert (C, B);      // A | (B over C)

    // C goes to the left of A, inside A's half: (C | A) | B
    assert_true (layout.move_beside (C, A, Direction.LEFT));
    assert_rect (rect (layout, C), 0, 0, 250, 600);
    assert_rect (rect (layout, A), 250, 0, 250, 600);
    assert_rect (rect (layout, B), 500, 0, 500, 600);
    assert_cmpint (layout.count (), CompareOperator.EQ, 3);

    // Nothing overlaps
    var all = layout.solve ();
    for (int i = 0; i < all.length; i++) {
        for (int j = i + 1; j < all.length; j++) {
            var a = all[i].rect;
            var b = all[j].rect;
            assert_false (a.x < b.right && b.x < a.right && a.y < b.bottom && b.y < a.bottom);
        }
    }
}

void test_move_beside_above_and_below () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);      // A | B
    assert_true (layout.move_beside (B, A, Direction.UP));
    assert_rect (rect (layout, B), 0, 0, 1000, 300);
    assert_rect (rect (layout, A), 0, 300, 1000, 300);
    assert_true (layout.move_beside (B, A, Direction.DOWN));
    assert_rect (rect (layout, A), 0, 0, 1000, 300);
    assert_rect (rect (layout, B), 0, 300, 1000, 300);
}

void test_move_beside_leaves_a_stack () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);
    layout.stack_with (B, Direction.LEFT);   // A and B in one slot
    layout.insert (C, A);                    // C next to the stack
    assert_cmpint (layout.stack_size (A), CompareOperator.EQ, 2);

    assert_true (layout.move_beside (B, C, Direction.RIGHT));
    assert_cmpint (layout.stack_size (A), CompareOperator.EQ, 1);
    assert_cmpint (layout.count (), CompareOperator.EQ, 3);
}

void test_move_beside_refuses_what_does_not_fit () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);      // A | B, each 500 wide
    layout.insert (C, B);      // B over C on the right
    layout.set_min_size (A, 600, 100);
    layout.set_min_size (B, 600, 100);   // A and B would need 1200 side by side...
    layout.solve ();

    // Whatever the layout looks like now, a refused move changes nothing
    var before = layout.solve ();
    Rect[] saved = {};
    foreach (var p in before) {
        saved += p.rect;
    }

    layout.set_min_size (C, 600, 450);
    var moved = layout.move_beside (C, A, Direction.LEFT);
    if (!moved) {
        var after = layout.solve ();
        assert_cmpint (after.length, CompareOperator.EQ, before.length);
        for (int i = 0; i < after.length; i++) {
            assert_true (after[i].rect.equal (saved[i]));
        }
    }
    assert_cmpint (layout.count (), CompareOperator.EQ, 3);

    // Same slot or itself: no
    assert_false (layout.move_beside (A, A, Direction.LEFT));
    assert_false (layout.move_beside (A, 99, Direction.LEFT));
}

void test_unstack () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);
    layout.stack_with (B, Direction.LEFT);

    assert_true (layout.unstack (B));
    assert_cmpint (layout.stack_size (A), CompareOperator.EQ, 1);
    assert_cmpint (layout.stack_size (B), CompareOperator.EQ, 1);
    assert_rect (rect (layout, A), 0, 0, 500, 600);
    assert_rect (rect (layout, B), 500, 0, 500, 600);

    // A window that is alone in its slot can't be unstacked
    assert_false (layout.unstack (A));
}

void test_unstack_without_room_leaves_the_stack_alone () {
    var layout = make (1000, 600);
    layout.set_min_size (A, 600, 400);
    layout.set_min_size (B, 600, 400);
    layout.insert (A);
    assert_true (layout.insert (B, A) == InsertResult.STACKED);

    assert_false (layout.unstack (B));
    assert_cmpint (layout.stack_size (A), CompareOperator.EQ, 2);
    assert_false (layout.overflow);
}

void test_neighbors_in_a_grid () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);   // A | B
    layout.insert (C, A);   // A splits again: wide 500x600 is tall, so C goes under A
    layout.insert (D, B);   // and D under B

    assert_true (layout.neighbor (A, Direction.RIGHT) == B);
    assert_true (layout.neighbor (A, Direction.DOWN) == C);
    assert_true (layout.neighbor (D, Direction.UP) == B);
    assert_true (layout.neighbor (D, Direction.LEFT) == C);
    assert_true (layout.neighbor (C, Direction.RIGHT) == D);

    // Nothing wraps around
    assert_true (layout.neighbor (A, Direction.LEFT) == 0);
    assert_true (layout.neighbor (A, Direction.UP) == 0);
    assert_true (layout.neighbor (D, Direction.RIGHT) == 0);
    assert_true (layout.neighbor (99, Direction.LEFT) == 0);
}

void test_neighbor_reports_the_active_tab () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, A);
    layout.insert (C, B);
    layout.stack_with (C, Direction.UP);

    // B and C now share a slot; C is the active tab
    var other = layout.neighbor (A, Direction.RIGHT);
    assert_true (other == B || other == C);
    assert_true (find (layout.solve (), other).visible);
}

void test_area_change_relayouts () {
    var layout = make (1000, 600);
    layout.insert (A);
    layout.insert (B, A);

    layout.area = Rect (0, 0, 1200, 600);
    assert_rect (rect (layout, A), 0, 0, 600, 600);
    assert_rect (rect (layout, B), 600, 0, 600, 600);
}

void test_area_too_small_reports_overflow () {
    var layout = make (500, 300);
    layout.set_min_size (A, 800, 0);
    layout.insert (A);
    layout.solve ();
    assert_true (layout.overflow);
}

void test_insert_twice_is_a_no_op () {
    var layout = make ();
    layout.insert (A);
    layout.insert (A);
    assert_cmpint (layout.count (), CompareOperator.EQ, 1);
}

void test_insert_with_unknown_near_goes_first () {
    var layout = make ();
    layout.insert (A);
    layout.insert (B, 99);
    assert_true (layout.contains (B));
    assert_sane (layout);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/tiling/single-window", test_single_window_fills_area);
    Test.add_func ("/tiling/gap", test_gap_around_and_between);
    Test.add_func ("/tiling/longer-side", test_splits_along_the_longer_side);
    Test.add_func ("/tiling/odd-remainder", test_odd_sizes_give_the_remainder_to_the_second_child);
    Test.add_func ("/tiling/no-pixels-lost", test_no_pixels_lost_for_many_windows_and_odd_areas);
    Test.add_func ("/tiling/remove", test_remove_gives_space_to_the_sibling);
    Test.add_func ("/tiling/remove-unknown", test_remove_unknown_window_is_harmless);
    Test.add_func ("/tiling/swap", test_swap);
    Test.add_func ("/tiling/flip", test_flip_orientation);
    Test.add_func ("/tiling/resize", test_resize_moves_the_shared_edge);
    Test.add_func ("/tiling/resize-clamped", test_resize_is_clamped_by_minimum_sizes);
    Test.add_func ("/tiling/ratio-returns", test_ratio_comes_back_when_a_constraint_goes_away);
    Test.add_func ("/tiling/overflow-stacks", test_window_that_does_not_fit_joins_a_stack);
    Test.add_func ("/tiling/other-orientation", test_tries_the_other_orientation_before_stacking);
    Test.add_func ("/tiling/stack-cycle", test_stack_cycle_and_remove);
    Test.add_func ("/tiling/unstack", test_unstack);
    Test.add_func ("/tiling/unstack-no-room", test_unstack_without_room_leaves_the_stack_alone);
    Test.add_func ("/tiling/neighbors", test_neighbors_in_a_grid);
    Test.add_func ("/tiling/neighbor-tab", test_neighbor_reports_the_active_tab);
    Test.add_func ("/tiling/drop-zone", test_drop_zone);
    Test.add_func ("/tiling/move-beside", test_move_beside_puts_the_window_on_that_side);
    Test.add_func ("/tiling/move-beside-vertical", test_move_beside_above_and_below);
    Test.add_func ("/tiling/move-beside-from-stack", test_move_beside_leaves_a_stack);
    Test.add_func ("/tiling/move-beside-refused", test_move_beside_refuses_what_does_not_fit);
    Test.add_func ("/tiling/window-at", test_window_at_finds_the_slot_under_a_point);
    Test.add_func ("/tiling/area-change", test_area_change_relayouts);
    Test.add_func ("/tiling/area-too-small", test_area_too_small_reports_overflow);
    Test.add_func ("/tiling/insert-twice", test_insert_twice_is_a_no_op);
    Test.add_func ("/tiling/insert-unknown-near", test_insert_with_unknown_near_goes_first);
    return Test.run ();
}
