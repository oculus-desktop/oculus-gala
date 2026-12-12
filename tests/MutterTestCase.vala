/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class Gala.MockPlugin : Meta.Plugin {
    /* Windows are shown, hidden and resized without animations, so tests that open client windows see them
     * mapped at once. */
    public override void map (Meta.WindowActor actor) {
        map_completed (actor);
    }

    public override void destroy (Meta.WindowActor actor) {
        destroy_completed (actor);
    }

    public override void minimize (Meta.WindowActor actor) {
        minimize_completed (actor);
    }

    public override void unminimize (Meta.WindowActor actor) {
        unminimize_completed (actor);
    }

    public override void size_change (Meta.WindowActor actor, Meta.SizeChange which_change, Mtk.Rectangle old_frame_rect, Mtk.Rectangle old_buffer_rect) {
        size_change_completed (actor);
    }
}

/**
 * Base class for tests that need to interact with Mutter and Clutter.
 * Sets up a Meta.Context, starts it, and provides access to the context
 * and stage for derived test classes. Note that the context and therefore
 * stage are shared between all tests and not recreated during set_up/tear_down,
 * because Mutter doesn't allow that.
 * If you need the main loop to run use {@link run_main_loop} and {@link quit_main_loop}
 * instead of {@link Meta.Context.run_main_loop} and {@link Meta.Context.terminate}.
 */
public abstract class Gala.MutterTestCase : Gala.TestCase {
    private const string[] MUTTER_BASE_ARGS = {
        "--wayland", "--headless", "--no-x11",
        "--wayland-display", "wayland-1"
    };

    /** How many 1280x720 virtual monitors the compositor has, side by side. The context is made once per process. */
    protected virtual uint monitor_count { get { return 1; } }

    protected Meta.Context? context { get; private set; }
    protected Clutter.Stage stage { get { return (Clutter.Stage) context.get_backend ().get_stage (); } }

    private MainLoop? main_loop;

    public override void set_up () {
        if (context == null) {
            /* We can only create the context once, because Mutter doesn't allow recreating it */
            context = new Meta.Context ("");

            string[] args = {};
            foreach (var arg in MUTTER_BASE_ARGS) {
                args += arg;
            }
            for (uint i = 0; i < monitor_count; i++) {
                args += "--virtual-monitor";
                args += "1280x720@60";
            }

            unowned var unowned_args = args;
            try {
                context.configure (ref unowned_args);
            } catch (Error e) {
                assert_no_error (e);
            }

            context.set_plugin_gtype (typeof (MockPlugin));

            try {
                context.setup ();
            } catch (Error e) {
                assert_no_error (e);
            }

            try {
                context.start ();
            } catch (Error e) {
                assert_no_error (e);
            }
        }

        main_loop = new MainLoop (null, false);
    }

    public override void tear_down () {
        main_loop = null;
    }

    protected void run_main_loop () {
        assert_true (main_loop != null);
        main_loop.run ();
    }

    protected void quit_main_loop () {
        assert_true (main_loop != null);
        main_loop.quit ();
    }
}
