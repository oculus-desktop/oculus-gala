/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

public class Gala.TitlebarStyleTest : TestCase {
    construct {
        add_test ("watson", test_watson);
        add_test ("stained glass", test_stained_glass);
        add_test ("tokyo", test_tokyo);
        add_test ("high contrast", test_high_contrast);
    }

    private static TitlebarStyle style (
        Drawing.Theme theme, bool dark, bool focused = true, bool high_contrast = false
    ) {
        return TitlebarStyle.create (theme, dark, focused, high_contrast, "mint");
    }

    private void test_watson () {
        var light = style (WATSON, false);
        assert_cmpint (light.corner_radius, CompareOperator.EQ, 6);
        assert_false (light.blur);
        assert_cmpfloat_with_epsilon (light.background.r, 0xdf / 255.0, 0.001);
        assert_cmpfloat_with_epsilon (style (WATSON, true).background.r, 0x2a / 255.0, 0.001);
        assert_cmpfloat (style (WATSON, false, false).gradient_top.a, CompareOperator.GT, light.gradient_top.a);
        assert_cmpint (style (WATSON, false, false).shadow_opacity, CompareOperator.LT, light.shadow_opacity);
        assert_cmpfloat_with_epsilon (light.close_hover.a, light.hover.a, 0.001);
    }

    private void test_stained_glass () {
        foreach (var dark in new bool[] { false, true }) {
            var glass = style (STAINED_GLASS, dark);
            assert_true (glass.blur);
            assert_cmpfloat_with_epsilon (glass.background.a, 0.75, 0.001);
            // Stained with the accent: greener than grey
            assert_cmpfloat (glass.background.g, CompareOperator.GT, glass.background.r);
        }
    }

    private void test_tokyo () {
        var night = style (TOKYO, true);
        assert_cmpint (night.corner_radius, CompareOperator.EQ, 0);
        assert_cmpint (night.button_radius, CompareOperator.EQ, 0);
        assert_cmpfloat_with_epsilon (night.background.b, 0x1e / 255.0, 0.001);
        assert_cmpfloat_with_epsilon (night.close_hover.r, 0xf7 / 255.0, 0.001);
        assert_cmpfloat_with_epsilon (night.gradient_top.a, 0, 0.001);
        var day = style (TOKYO, false);
        assert_cmpfloat_with_epsilon (day.background.b, 0xe3 / 255.0, 0.001);
        assert_cmpfloat_with_epsilon (day.close_hover_icon.r, 1, 0.001);
    }

    private void test_high_contrast () {
        foreach (var theme in new Drawing.Theme[] { WATSON, STAINED_GLASS, TOKYO }) {
            foreach (var dark in new bool[] { false, true }) {
                var high = style (theme, dark, true, true);
                assert_false (high.blur);
                assert_cmpfloat_with_epsilon (high.background.a, 1, 0.001);
                assert_cmpfloat_with_epsilon (high.text.r, dark ? 1 : 0, 0.001);
                assert_cmpfloat_with_epsilon (high.text_shadow.a, 0, 0.001);
                assert_cmpfloat (high.outline.a, CompareOperator.GE, 0.5);
            }
        }
    }
}
