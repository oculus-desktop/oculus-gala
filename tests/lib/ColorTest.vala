/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

public class Gala.ColorTest : TestCase {
    construct {
        add_test ("Parsing and serialising", test_serialise);
        add_test ("Hue, saturation and value", test_hsv);
        add_test ("Limits and shading", test_shading);
    }

    private static void assert_rgb (Drawing.Color color, double r, double g, double b) {
        assert_cmpfloat_with_epsilon (color.R, r, 0.005);
        assert_cmpfloat_with_epsilon (color.G, g, 0.005);
        assert_cmpfloat_with_epsilon (color.B, b, 0.005);
    }

    private void test_serialise () {
        var color = new Drawing.Color.from_string ("#336699");
        assert_rgb (color, 0.2, 0.4, 0.6);
        assert_true (color.A == 1);

        var number = color.to_int ();
        assert_true (Drawing.Color.alpha_from_int (number) == 255);
        assert_true (Drawing.Color.red_from_int (number) == 0x33);
        assert_true (Drawing.Color.green_from_int (number) == 0x66);
        assert_true (Drawing.Color.blue_from_int (number) == 0x99);
        assert_rgb (new Drawing.Color.from_int (number), 0.2, 0.4, 0.6);
        assert_true (color.to_string () == new Drawing.Color (0.2, 0.4, 0.6, 1).to_string ());

        assert_true (color.settings_serialize () == "51;;102;;153;;255");
        // Values out of range are brought back into it
        color.settings_deserialize ("999;;-4;;51;;255");
        assert_rgb (color, 1, 0, 0.2);
    }

    private void test_hsv () {
        // One colour in each sixth of the hue circle, there and back again
        double[] hues = { 30, 90, 150, 210, 270, 330 };
        foreach (var hue in hues) {
            var color = new Drawing.Color (0.8, 0.2, 0.2, 1).set_hue (hue);
            assert_cmpfloat_with_epsilon (color.get_hue (), hue, 0.01);
            assert_cmpfloat_with_epsilon (color.get_sat (), 0.75, 0.001);
            assert_cmpfloat_with_epsilon (color.get_val (), 0.8, 0.001);
        }

        var grey = new Drawing.Color (0.5, 0.5, 0.5, 1);
        assert_true (grey.get_hue () == 0 && grey.get_sat () == 0);
        var black = new Drawing.Color (0, 0, 0, 1);
        assert_true (black.get_sat () == 0 && black.get_val () == 0);

        var red = new Drawing.Color (1, 0, 0, 1);
        assert_rgb (red.add_hue (-120), 0, 0, 1);
        assert_rgb (red.add_hue (480), 1, 0, 0);
        assert_rgb (red.set_sat (0.5), 1, 0.5, 0.5);
        assert_rgb (red.set_val (0.5), 0.5, 0.25, 0.25);
        assert_true (red.set_alpha (0.25).A == 0.25);
    }

    private void test_shading () {
        var color = new Drawing.Color (0.5, 0.25, 0.25, 1);
        assert_cmpfloat_with_epsilon (color.set_min_sat (0.2).get_sat (), 0.5, 0.001);
        assert_cmpfloat_with_epsilon (color.set_min_sat (0.8).get_sat (), 0.8, 0.001);
        assert_cmpfloat_with_epsilon (color.set_max_sat (0.4).get_sat (), 0.4, 0.001);
        assert_cmpfloat_with_epsilon (color.set_min_value (0.7).get_val (), 0.7, 0.001);
        assert_cmpfloat_with_epsilon (color.set_max_val (0.6).get_val (), 0.6, 0.001);
        assert_cmpfloat_with_epsilon (color.multiply_sat (10).get_sat (), 1, 0.001);
        assert_cmpfloat_with_epsilon (color.brighten_val (0.5).get_val (), 0.8, 0.001);
        assert_cmpfloat_with_epsilon (color.darken_val (0.5).get_val (), 0.7, 0.001);
        assert_cmpfloat_with_epsilon (color.darken_by_sat (0.5).get_val (), 0.2, 0.001);
    }
}
