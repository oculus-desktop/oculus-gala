/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

public class Gala.BufferSurfaceTest : TestCase {
    private delegate void Blur (Drawing.BufferSurface surface);

    construct {
        add_test ("clear-and-pixbuf", test_clear_and_pixbuf);
        add_test ("average-colour", test_average);
        add_test ("surfaces-from-a-model", test_models);
        add_test ("fast-blur", () => check_blur ((s) => s.fast_blur (3, 2)));
        add_test ("exponential-blur", () => check_blur ((s) => s.exponential_blur (3)));
        add_test ("gaussian-blur", () => check_blur ((s) => s.gaussian_blur (3)));
        add_test ("blur-without-effect", test_no_blur);
        add_test ("rounded-rectangle", test_rounded_rectangle);
        add_test ("average-of-pixbuf", test_pixbuf_average);
    }

    private static void fill (Drawing.BufferSurface surface, double r, double g, double b, double a) {
        surface.context.set_operator (Cairo.Operator.SOURCE);
        surface.context.set_source_rgba (r, g, b, a);
        surface.context.paint ();
        surface.context.set_operator (Cairo.Operator.OVER);
    }

    private static uint8 alpha_at (Drawing.BufferSurface surface, int x, int y) {
        var pixbuf = surface.load_to_pixbuf ();
        unowned uint8[] pixels = pixbuf.get_pixels ();
        return pixels[y * pixbuf.rowstride + x * 4 + 3];
    }

    private void test_clear_and_pixbuf () {
        var surface = new Drawing.BufferSurface (4, 4);
        fill (surface, 1, 0.5, 0, 1);

        var pixbuf = surface.load_to_pixbuf ();
        unowned uint8[] pixels = pixbuf.get_pixels ();
        assert_cmpint (pixbuf.width, CompareOperator.EQ, 4);
        assert_cmpint (pixels[0], CompareOperator.EQ, 255);
        assert_cmpint (pixels[1], CompareOperator.GE, 127);
        assert_cmpint (pixels[1], CompareOperator.LE, 128);
        assert_cmpint (pixels[2], CompareOperator.EQ, 0);
        assert_cmpint (pixels[3], CompareOperator.EQ, 255);

        surface.clear ();
        assert_cmpint (alpha_at (surface, 2, 2), CompareOperator.EQ, 0);
    }

    private void test_average () {
        var surface = new Drawing.BufferSurface (8, 8);
        fill (surface, 1, 0, 0, 1);

        var color = surface.average_color ();
        assert_true (color.R > 0.5);
        assert_cmpfloat_with_epsilon (color.G, 0, 0.01);
        assert_cmpfloat_with_epsilon (color.B, 0, 0.01);
    }

    private void test_models () {
        var model = new Drawing.BufferSurface (4, 4);
        var from_surface = new Drawing.BufferSurface.with_surface (6, 3, model.surface);
        var from_buffer = new Drawing.BufferSurface.with_buffer_surface (2, 5, model);

        fill (from_surface, 0, 0, 1, 1);
        assert_cmpint (from_surface.load_to_pixbuf ().width, CompareOperator.EQ, 6);
        assert_cmpint (from_buffer.load_to_pixbuf ().height, CompareOperator.EQ, 5);
        assert_cmpint (alpha_at (from_surface, 5, 2), CompareOperator.EQ, 255);
        assert_cmpint (alpha_at (from_buffer, 1, 4), CompareOperator.EQ, 0);
    }

    /* A blur moves coverage from the painted square into its surroundings */
    private void check_blur (Blur blur) {
        var surface = new Drawing.BufferSurface (32, 32);
        surface.context.set_source_rgba (1, 1, 1, 1);
        surface.context.rectangle (12, 12, 8, 8);
        surface.context.fill ();
        assert_cmpint (alpha_at (surface, 10, 16), CompareOperator.EQ, 0);

        blur (surface);

        assert_cmpint (alpha_at (surface, 10, 16), CompareOperator.GT, 0);
        assert_cmpint (alpha_at (surface, 16, 10), CompareOperator.GT, 0);
        assert_cmpint (alpha_at (surface, 16, 16), CompareOperator.LT, 255);
        assert_cmpint (alpha_at (surface, 16, 16), CompareOperator.GT, alpha_at (surface, 10, 16));
    }

    private void test_no_blur () {
        var surface = new Drawing.BufferSurface (8, 8);
        surface.context.rectangle (2, 2, 4, 4);
        surface.context.set_source_rgba (1, 1, 1, 1);
        surface.context.fill ();

        surface.fast_blur (0);
        surface.fast_blur (2, 0);
        // A radius larger than the surface cannot be blurred
        surface.fast_blur (20);
        surface.exponential_blur (0);

        assert_cmpint (alpha_at (surface, 3, 3), CompareOperator.EQ, 255);
        assert_cmpint (alpha_at (surface, 1, 1), CompareOperator.EQ, 0);
    }

    private void test_rounded_rectangle () {
        var surface = new Drawing.BufferSurface (20, 20);
        Drawing.Utilities.cairo_rounded_rectangle (surface.context, 0, 0, 20, 20, 8);
        surface.context.set_source_rgba (0, 0, 0, 1);
        surface.context.fill ();

        assert_cmpint (alpha_at (surface, 0, 0), CompareOperator.EQ, 0);
        assert_cmpint (alpha_at (surface, 19, 19), CompareOperator.EQ, 0);
        assert_cmpint (alpha_at (surface, 10, 0), CompareOperator.EQ, 255);
        assert_cmpint (alpha_at (surface, 10, 10), CompareOperator.EQ, 255);
    }

    private void test_pixbuf_average () {
        var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, 4, 4);
        pixbuf.fill (0x00ff00ff);

        var color = Drawing.Utilities.average_color (pixbuf);
        assert_true (color.G > 0.5);
        assert_cmpfloat_with_epsilon (color.R, 0, 0.01);
        assert_cmpfloat_with_epsilon (color.B, 0, 0.01);
    }
}
