/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Light or dark text over see-through glass, asked by a real client of what is behind its window. */
public class Gala.ContrastTest : WindowTestCase {
    private const string LIGHT_TEXT = "0";
    private const string DARK_TEXT = "1";
    // Long enough for several of the compositor's looks, which are a quarter of a second apart
    private const uint SILENCE_MS = 1500;

    private Clutter.Actor? background;
    private Subprocess? client;
    private string[] answers = {};

    construct {
        add_test ("answers-follow-what-is-behind", test_follows);
        add_test ("solid-glass-decides-by-itself", test_solid_glass);
        add_test ("narrow-windows-are-not-answered", test_narrow);
        add_test ("pop-ups-are-not-answered", test_popup);
    }

    protected override void compositor_started () {
        init_contrast (context);
    }

    public override void set_up () {
        base.set_up ();
        answers = {};
        background = new Clutter.Actor () { width = stage.width, height = stage.height };
        stage.insert_child_at_index (background, 0);
    }

    public override void tear_down () {
        client.force_exit ();
        client = null;
        background.destroy ();
        wait_for (() => context.get_display ().list_all_windows ().length () == 0);
        base.tear_down ();
    }

    private void paint_background (uint8 level) {
        background.background_color = { level, level, level, 255 };
    }

    private void start_client (string width, string alpha = "128", string? mode = null) {
        var launcher = new SubprocessLauncher (STDOUT_PIPE);
        launcher.unsetenv ("DISPLAY");
        launcher.setenv ("WAYLAND_DISPLAY", DISPLAY_NAME, true);
        launcher.setenv ("GDK_BACKEND", "wayland", true);
        launcher.setenv ("GSK_RENDERER", "cairo", true);
        launcher.setenv ("GTK_A11Y", "none", true);
        launcher.setenv ("NO_AT_BRIDGE", "1", true);

        string[] args = { Environment.get_variable ("GALA_CONTRAST_CLIENT"), width, "300", alpha };
        if (mode != null) {
            args += mode;
        }

        try {
            client = launcher.spawnv (args);
        } catch (Error e) {
            assert_no_error (e);
        }

        read_answers.begin (new DataInputStream (client.get_stdout_pipe ()));
    }

    private async void read_answers (DataInputStream stream) {
        try {
            string? line;
            while ((line = yield stream.read_line_async ()) != null) {
                answers += line;
            }
        } catch (Error e) {
            debug ("The client went away: %s", e.message);
        }
    }

    private void wait_for_answers (int count) {
        wait_for (() => answers.length >= count);
    }

    private void wait_for_silence () {
        var done = false;
        Timeout.add_once (SILENCE_MS, () => done = true);
        wait_for (() => done);
    }

    private void test_follows () {
        paint_background (255);
        start_client ("400");
        wait_for_answers (1);
        assert_cmpstr (answers[0], CompareOperator.EQ, DARK_TEXT);

        paint_background (0);
        wait_for_answers (2);
        assert_cmpstr (answers[1], CompareOperator.EQ, LIGHT_TEXT);

        // Nothing is said again while nothing changes
        wait_for_silence ();
        assert_cmpint (answers.length, CompareOperator.EQ, 2);

        paint_background (255);
        wait_for_answers (3);
        assert_cmpstr (answers[2], CompareOperator.EQ, DARK_TEXT);
    }

    private void test_solid_glass () {
        paint_background (255);
        start_client ("400", "255");
        wait_for_answers (1);
        assert_cmpstr (answers[0], CompareOperator.EQ, LIGHT_TEXT);
    }

    private void test_narrow () {
        paint_background (255);
        start_client ("150");
        wait_for (() => context.get_display ().list_all_windows ().length () == 1);
        wait_for_silence ();
        assert_cmpint (answers.length, CompareOperator.EQ, 0);
    }

    private void test_popup () {
        paint_background (255);
        start_client ("400", "128", "popup");
        wait_for (() => context.get_display ().list_all_windows ().length () == 2);
        wait_for_silence ();
        assert_cmpint (answers.length, CompareOperator.EQ, 0);
    }
}
