/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

public class Gala.ThemeTest : TestCase {
    construct {
        add_test ("names", test_names);
        add_test ("colours", test_colours);
        add_test ("accents", test_accents);
        add_test ("the style manager follows the settings", test_style_manager);
    }

    private void test_names () {
        assert_true (Drawing.Theme.from_string ("watson") == Drawing.Theme.WATSON);
        assert_true (Drawing.Theme.from_string ("stained-glass") == Drawing.Theme.STAINED_GLASS);
        assert_true (Drawing.Theme.from_string ("tokyo") == Drawing.Theme.TOKYO);
        assert_true (Drawing.Theme.from_string ("something-new") == Drawing.Theme.WATSON);
        assert_cmpint (Drawing.Theme.WATSON.radius (6), CompareOperator.EQ, 6);
        assert_cmpint (Drawing.Theme.STAINED_GLASS.radius (6), CompareOperator.EQ, 6);
        assert_cmpint (Drawing.Theme.TOKYO.radius (6), CompareOperator.EQ, 0);
    }

    private void test_colours () {
        var grey = Drawing.Rgba (0x808080, 0.5);
        assert_cmpfloat_with_epsilon (grey.r, 128 / 255.0, 0.001);
        assert_cmpfloat_with_epsilon (grey.mix (Drawing.Rgba (0x000000), 0.5).g, 64 / 255.0, 0.001);
        assert_cmpfloat_with_epsilon (grey.fade (0.5).a, 0.25, 0.001);
        assert_cmpfloat_with_epsilon (grey.shade (4).b, 1, 0.001);
        var cogl = Drawing.Rgba (0x102030, 1).to_cogl ();
        assert_cmpint (cogl.red, CompareOperator.EQ, 0x10);
        assert_cmpint (cogl.green, CompareOperator.EQ, 0x20);
        assert_cmpint (cogl.blue, CompareOperator.EQ, 0x30);
        assert_cmpint (cogl.alpha, CompareOperator.EQ, 255);
    }

    private void test_accents () {
        assert_cmpstr (Drawing.Accent.from_gtk_theme ("io.elementary.stylesheet.mint"), CompareOperator.EQ, "mint");
        assert_cmpstr (Drawing.Accent.from_gtk_theme ("io.elementary.stylesheet.grape-glass"), CompareOperator.EQ, "grape");
        assert_cmpstr (Drawing.Accent.from_gtk_theme ("io.elementary.stylesheet.lime-tokyo"), CompareOperator.EQ, "lime");
        assert_cmpstr (Drawing.Accent.from_gtk_theme ("io.elementary.stylesheet.puce"), CompareOperator.EQ, "blueberry");
        assert_cmpstr (Drawing.Accent.from_gtk_theme ("Adwaita"), CompareOperator.EQ, "blueberry");

        // Each accent has a colour of its own, in both styles of both kinds of theme
        foreach (var dark in new bool[] { false, true }) {
            var watson = new GenericSet<string> (str_hash, str_equal);
            var tokyo = new GenericSet<string> (str_hash, str_equal);
            foreach (unowned var name in Drawing.Accent.NAMES) {
                var w = Drawing.Accent.watson (name, dark);
                var t = Drawing.Accent.tokyo (name, dark);
                watson.add ("%.3f %.3f %.3f".printf (w.r, w.g, w.b));
                tokyo.add ("%.3f %.3f %.3f".printf (t.r, t.g, t.b));
            }
            assert_cmpuint (watson.length, CompareOperator.EQ, Drawing.Accent.NAMES.length);
            assert_cmpuint (tokyo.length, CompareOperator.EQ, Drawing.Accent.NAMES.length);
        }
    }

    private void test_style_manager () {
        unowned var style = Drawing.StyleManager.get_instance ();
        var theme = new Settings ("io.elementary.settings-daemon.interface");
        var changes = 0;
        var handler = style.theme_changed.connect (() => changes++);

        theme.set_string ("theme", "tokyo");
        settle ();
        assert_true (style.theme == Drawing.Theme.TOKYO);
        var interface_settings = new Settings ("org.gnome.desktop.interface");
        interface_settings.set_string ("gtk-theme", "io.elementary.stylesheet.mint-tokyo");
        settle ();
        assert_cmpstr (style.accent_name, CompareOperator.EQ, "mint");

        var a11y = new Settings ("org.gnome.desktop.a11y.interface");
        a11y.set_boolean ("high-contrast", true);
        settle ();
        assert_true (style.high_contrast);
        assert_cmpint (changes, CompareOperator.EQ, 3);

        theme.reset ("theme");
        interface_settings.reset ("gtk-theme");
        a11y.reset ("high-contrast");
        settle ();
        style.disconnect (handler);
    }

    private void settle () {
        while (MainContext.default ().iteration (false)) {
        }
    }
}
