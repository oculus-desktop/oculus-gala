/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

public class Gala.ShadowEffectTest : TestCase {
    construct {
        add_test ("Nine slices of one small texture draw the whole shadow", test_slices);
    }

    private static void check (int width, int height, int shadow_size, int radius) {
        var patch = ShadowEffect.get_patch_size (shadow_size, radius);
        var whole = ShadowEffect.get_shadow_data (width, height, shadow_size, radius);
        var small = ShadowEffect.get_shadow_data (patch, patch, shadow_size, radius);
        var slices = ShadowEffect.get_slices (0, 0, width, height, (patch - 1) / 2, patch);
        assert_cmpint (slices.length, CompareOperator.EQ, 8);

        var covered = 0;
        foreach (var slice in slices) {
            for (int y = (int) slice.y1; y < (int) slice.y2; y++) {
                for (int x = (int) slice.x1; x < (int) slice.x2; x++) {
                    var s = slice.s1 + (x + 0.5f - slice.x1) / (slice.x2 - slice.x1) * (slice.s2 - slice.s1);
                    var t = slice.t1 + (y + 0.5f - slice.y1) / (slice.y2 - slice.y1) * (slice.t2 - slice.t1);
                    var texel = small[(int) (t * patch) * patch + (int) (s * patch)];
                    if (texel != whole[y * width + x]) {
                        error ("%dx%d: (%d, %d) is %u, not %u", width, height, x, y, texel, whole[y * width + x]);
                    }

                    covered++;
                }
            }
        }

        // What no slice draws is empty
        var corner = (patch - 1) / 2;
        assert_cmpint (covered, CompareOperator.EQ, width * height - (width - 2 * corner) * (height - 2 * corner));
        for (int y = corner; y < height - corner; y++) {
            for (int x = corner; x < width - corner; x++) {
                assert_cmpuint (whole[y * width + x], CompareOperator.EQ, 0);
            }
        }
    }

    private void test_slices () {
        check (400, 300, 26, 9);
        check (101, 73, 26, 9);
        check (200, 120, 9, 9);
        check (64, 64, 3, 0);
    }
}
