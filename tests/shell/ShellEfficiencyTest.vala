/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Work the shell must not keep doing, and things it must let go of. */
public class Gala.ShellEfficiencyTest : ShellTestCase {
    construct {
        add_test ("closed-windows-thumbnails-are-freed", test_clones_freed);
        add_test ("thumbnails-are-not-rebuilt-while-hidden", test_hidden_clones);
        add_test ("titlebar-is-not-redrawn-by-moving", test_titlebar);
        add_test ("blur-is-forgotten-with-its-window", test_blur);
        add_test ("blur-keeps-its-buffers", test_blur_buffers);
        add_test ("old-view-background-is-freed", test_view_background);
        add_test ("clipboard-png-does-not-block", test_encode);
    }

    public override void set_up () {
        base.set_up ();
        wait_for_name ("com.oculusdesktop.gala");
    }

    private unowned MultitaskingView view { get { return (MultitaskingView) find_actor (typeof (MultitaskingView)); } }

    private WindowClone? clone_of (Meta.Window window) {
        var clones = find_actors (stage, typeof (WindowClone));
        for (int i = 0; i < clones.length; i++) {
            if (((WindowClone) clones[i]).window == window) {
                return (WindowClone) clones[i];
            }
        }

        return null;
    }

    private void test_clones_freed () {
        var window = shown_window ();
        wait_for (() => clone_of (window) != null);

        // Every thumbnail of the window: the view's, and the window switcher's if it has one
        var alive = 0;
        var clones = find_actors (stage, typeof (WindowClone));
        for (int i = 0; i < clones.length; i++) {
            alive++;
            clones[i].weak_ref (() => alive--);
        }

        assert_cmpint (alive, CompareOperator.GT, 0);
        window.@delete (display.get_current_time ());
        wait_for (() => alive == 0);
    }

    private void test_hidden_clones () {
        var window = shown_window ();
        wait_for (() => clone_of (window) != null);
        var clone = clone_of (window);

        // Open and close the view, so that the thumbnail has a slot
        var bindings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        bindings.set_strv ("toggle-multitasking-view", { "<Super>s" });
        sleep (100);
        press ({ Clutter.Key.Super_L, Clutter.Key.s });
        wait_for (() => view.opened && !view.animating);
        press ({ Clutter.Key.Super_L, Clutter.Key.s });
        wait_for (() => !view.opened && !view.visible);
        settle ();

        var frame = window.get_frame_rect ();
        window.move_frame (true, frame.x + 40, frame.y + 30);
        wait_for (() => clone.targets_stale);

        press ({ Clutter.Key.Super_L, Clutter.Key.s });
        wait_for (() => view.opened && !view.animating);
        assert_false (clone.targets_stale);
        press ({ Clutter.Key.Super_L, Clutter.Key.s });
        wait_for (() => !view.visible);
    }

    private void test_titlebar () {
        var window = shown_window ();
        var bar = new ServerTitlebar (window);
        bar.attach ();
        settle ();

        var draws = 0;
        var handler = ((Drawing.Canvas) bar.content).draw.connect (() => draws++);

        var frame = window.get_frame_rect ();
        for (int i = 1; i <= 5; i++) {
            window.move_frame (true, frame.x + i * 10, frame.y + i * 10);
            sleep (50);
        }

        assert_cmpint (draws, CompareOperator.EQ, 0);

        // What is drawn does change with the style
        var style = Drawing.StyleManager.get_instance ();
        var interface_settings = new GLib.Settings ("org.gnome.desktop.interface");
        var scheme = style.prefers_color_scheme;
        interface_settings.set_string ("color-scheme", scheme == DARK ? "default" : "prefer-dark");
        if (style.prefers_color_scheme == scheme) {
            window.maximize ();
        }

        wait_for (() => draws > 0);
        interface_settings.reset ("color-scheme");

        ((Drawing.Canvas) bar.content).disconnect (handler);
        bar.detach ();
    }

    private void test_blur () {
        var window = shown_window ();
        unowned var blur = BlurManager.get_instance ();
        var before = blur.n_blurred_windows;

        blur.add_blur (window, 0, 0, 0, 0, 9);
        blur.add_blur (window, 0, 0, 0, 0, 9);
        assert_cmpuint (blur.n_blurred_windows, CompareOperator.EQ, before + 1);

        window.@delete (display.get_current_time ());
        wait_for (() => blur.n_blurred_windows == before);
    }

    /* The brightness of one pixel of the stage, painted now */
    private int brightness (int x, int y) {
        var pixel = new uint8[4];
        try {
            stage.paint_to_buffer ({ x, y, 1, 1 }, 1.0f, pixel, 4, Cogl.PixelFormat.RGBA_8888_PRE, null,
                Clutter.PaintFlag.NO_CURSORS);
        } catch (Error e) {
            assert_no_error (e);
        }

        return (pixel[0] + pixel[1] + pixel[2]) / 3;
    }

    private void test_blur_buffers () {
        var black = new Clutter.Actor () { background_color = Cogl.Color.from_string ("#000000") };
        black.set_position (0, 0);
        black.set_size (200, 200);
        var white = new Clutter.Actor () { background_color = Cogl.Color.from_string ("#ffffff") };
        white.set_position (200, 0);
        white.set_size (200, 200);

        var effect = new BackgroundBlurEffect (24, 0, 1.0f);
        var blurred = new Clutter.Actor ();
        blurred.set_position (100, 50);
        blurred.set_size (200, 100);
        blurred.add_effect (effect);

        stage.add_child (black);
        stage.add_child (white);
        stage.add_child (blurred);
        settle ();

        // Far from the edge the colours are as they were; at the edge they have run into each other
        assert_cmpint (brightness (120, 100), CompareOperator.LT, 40);
        assert_cmpint (brightness (280, 100), CompareOperator.GT, 215);
        assert_cmpint (brightness (198, 100), CompareOperator.GT, 60);
        assert_cmpint (brightness (202, 100), CompareOperator.LT, 195);
        // Outside the blurred actor the edge stays sharp
        assert_cmpint (brightness (198, 20), CompareOperator.LT, 10);

        var built = effect.buffers_built;
        assert_cmpuint (built, CompareOperator.GT, 0);
        for (int i = 0; i < 10; i++) {
            blurred.queue_redraw ();
            sleep (20);
        }
        assert_cmpuint (effect.buffers_built, CompareOperator.EQ, built);

        blurred.set_size (180, 100);
        settle ();
        brightness (120, 100);
        assert_cmpuint (effect.buffers_built, CompareOperator.EQ, built + 1);

        // Faded out it blurs nothing, and still draws what is behind it
        blurred.opacity = 0;
        settle ();
        assert_cmpint (brightness (198, 100), CompareOperator.LT, 10);

        blurred.destroy ();
        black.destroy ();
        white.destroy ();
    }

    private void test_view_background () {
        unowned var old = find_actors (view, typeof (BackgroundManager))[0];
        var weak_background = GLib.WeakRef (old);
        display.get_context ().get_backend ().get_monitor_manager ().monitors_changed ();
        wait_for (() => weak_background.get () == null);
    }

    private void test_encode () {
        var image = new Cairo.ImageSurface (Cairo.Format.ARGB32, 3000, 2000);
        var cr = new Cairo.Context (image);
        cr.set_source_rgb (0.5, 0.25, 0.75);
        cr.paint ();
        image.flush ();

        uint8[]? png = null;
        var ticks = 0;
        var tick = Timeout.add (1, () => {
            ticks++;
            return Source.CONTINUE;
        });
        ScreenshotManager.encode_png.begin (image, (obj, res) => {
            try {
                png = ScreenshotManager.encode_png.end (res);
            } catch (Error e) {
                assert_no_error (e);
            }
        });
        wait_for (() => png != null);
        Source.remove (tick);

        // The main loop kept running while it was compressed
        assert_cmpint (ticks, CompareOperator.GT, 0);
        assert_true (png.length > 8 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G');
    }
}
