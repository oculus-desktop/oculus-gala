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

    /** The window manager plugin the compositor loads; the default one does nothing but complete effects. */
    protected virtual Type plugin_type { get { return typeof (MockPlugin); } }

    /** Called once per process, straight after the compositor started. */
    protected virtual void compositor_started () {
    }

    /*
     * Vala doesn't have async delegates so this has to match the signature of
     * an async test method. Then we can just cast the test method to this.
     */
    [CCode (instance_pos = 0)]
    public delegate void AsyncTestMethod (TaskReadyCallback callback);

    private class AsyncTestData {
        public AsyncTestMethod test_method;

        public AsyncTestData (AsyncTestMethod test_method) {
            this.test_method = test_method;
        }
    }

    protected Meta.Context? context { get; private set; }
    protected Clutter.Stage stage { get { return (Clutter.Stage) context.get_backend ().get_stage (); } }

    private HashTable<string, AsyncTestData> async_tests = new HashTable<string, AsyncTestData> (str_hash, str_equal);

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

            context.set_plugin_gtype (plugin_type);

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

            compositor_started ();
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

    /**
     * Adds an async test method. The method will be called while the main loop
     * is running and once the method ends the main loop is quit.
     * Note since vala doesn't allow async delegates you have to cast your async method
     * to AsyncTestMethod.
     */
    protected void add_async_test (string name, AsyncTestMethod test_method) {
        async_tests[name] = new AsyncTestData (test_method);
        add_test (name, run_async_test);
    }

    private void run_async_test () {
        var path = Test.get_path ();
        var name = Path.get_basename (path);

        assert_true (async_tests.contains (name));
        assert_true (main_loop != null);
        assert_true (!main_loop.is_running ());

        Idle.add (() => {
            AsyncTestData data = async_tests[name];
            data.test_method (() => quit_main_loop ());
            return Source.REMOVE;
        });

        run_main_loop ();
    }

    protected async void wait (int milliseconds) {
        assert_true (main_loop != null);
        assert_true (main_loop.is_running ());

        Timeout.add_once (milliseconds, () => {
            wait.callback ();
        });

        yield;
    }

    protected async void wait_idle () {
        assert_true (main_loop != null);
        assert_true (main_loop.is_running ());

        Idle.add_once (() => {
            wait_idle.callback ();
        });

        yield;
    }
}
