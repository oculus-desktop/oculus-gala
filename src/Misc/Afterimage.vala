/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Keeps the greeter's last frame on screen across the swap to the user's session (docs/adr/0035-afterimage.md).
 *
 * In the greeter's compositor, Prepare () unblurs the wallpaper, writes what is on screen to /run/oculus-afterimage and
 * has oculus-afterimage paint it into the framebuffer, which the kernel puts back when this compositor exits.
 * In the user's compositor, the same frame is shown on top of everything while the shell starts, then fades away and
 * the dock and the rest of the indicators come in.
 *
 * At boot the greeter's compositor does the same with what the boot splash showed: oculus-afterimage keeps a copy
 * of it, which is on top from the first frame and fades away when the login window is there.
 */
[DBus (name = "com.oculusdesktop.gala.Afterimage")]
public class Gala.Afterimage : GLib.Object {
    // Only the tests put them anywhere else
    internal static string directory = "/run/oculus-afterimage";
    internal static string socket = "/run/oculus-afterimage/hold.sock";
    private const uint UNBLUR_MS = 300;
    private const uint FADE_OUT_MS = 550;
    // Safety: a panel that never shows must not leave a frozen picture on the screen
    private const uint TIMEOUT_SECONDS = 8;
    // The panel slides in behind the frame; let it finish before the frame goes
    private const uint SETTLE_MS = 150;
    private const uint FADE_MS = 250;
    // The greeter's window is mapped before its contents fade in: the two fades cross
    private const uint BOOT_SETTLE_MS = 250;
    private const uint BOOT_FADE_MS = 450;
    private const int SPINNER_SIZE = 40;
    // A login that is quick should not flash a spinner
    private const uint SPINNER_DELAY_MS = 350;

    private static Afterimage? instance;

    public static unowned Afterimage? get_default () {
        return instance;
    }

    /** True from the start of a session that follows a greeter until the frame has gone. Wingpanel follows it. */
    public bool showing { get; private set; default = false; }

    private WindowManagerGala wm;
    private LockScreen lock_screen;
    private Clutter.Actor? overlay = null;
    private uint timeout_id = 0;
    private bool panels_ready = false;
    private bool on_splash = false;
    private SList<PanelWindow> waiting_panels = new SList<PanelWindow> ();

    [DBus (visible = false)]
    public static void init (WindowManagerGala wm, LockScreen lock_screen) {
        instance = new Afterimage (wm, lock_screen);

        Bus.own_name (
            SESSION, "com.oculusdesktop.gala.Afterimage", NONE,
            (connection) => {
                try {
                    connection.register_object ("/com/oculusdesktop/gala/Afterimage", instance);
                } catch (Error e) {
                    warning ("Cannot export the afterimage service: %s", e.message);
                }
            },
            null,
            (connection, name) => warning ("Lost the name %s", name)
        );

        // The first compositor of a boot is the greeter's, or the first-boot setup session's
        if (!instance.show_splash () && !SessionSettings.is_greeter ()) {
            instance.show_frame ();
        }
    }

    private Afterimage (WindowManagerGala wm, LockScreen lock_screen) {
        this.wm = wm;
        this.lock_screen = lock_screen;
    }

    // --- greeter side ---------------------------------------------------------------------------------------------

    /**
     * Makes the screen look like the session that is about to start and asks the helper to hold it. Returns whether
     * the helper holds the frame; either way the login goes on.
     */
    public async bool prepare () throws DBusError, IOError {
        if (!SessionSettings.is_greeter ()) {
            return false;
        }

        // The login window fades away (the greeter fades its own widgets at the same time)
        var group = lock_screen.window_group;
        group.save_easing_state ();
        group.set_easing_duration (FADE_OUT_MS);
        group.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUAD);
        group.opacity = 0;
        group.restore_easing_state ();
        // The wallpaper comes into focus while the window fades
        yield unblur ();
        yield wait (FADE_OUT_MS > UNBLUR_MS ? FADE_OUT_MS - UNBLUR_MS + 20 : 20);
        group.visible = false;
        // One more frame, so what was just drawn is what is captured
        yield wait (50);

        DirUtils.create_with_parents (directory, 0755);
        var display = wm.get_display ();
        var written = 0;
        for (var i = 0; i < display.get_n_monitors (); i++) {
            if (capture (i)) {
                written++;
            }
        }

        if (written == 0) {
            return false;
        }

        var held = yield hold ();
        if (!held) {
            remove_frames ();
        }

        return held;
    }

    private void remove_frames () {
        try {
            var dir = Dir.open (directory);
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (name.has_prefix ("frame-") || name.has_prefix (".frame-")) {
                    FileUtils.unlink (Path.build_filename (directory, name));
                }
            }
        } catch (Error e) {
            // nothing to remove
        }
    }

    /**
     * Called by the greeter once the session has been started. greetd starts the session only when the greeter's
     * compositor has exited, and waits 5 seconds for it to do so before it kills it.
     */
    public void finish_greeter () throws DBusError, IOError {
        if (!SessionSettings.is_greeter ()) {
            return;
        }

        Timeout.add (30, () => {
            wm.get_display ().get_context ().terminate ();
            return Source.REMOVE;
        });
    }

    private async void wait (uint milliseconds) {
        Timeout.add (milliseconds, () => {
            wait.callback ();
            return Source.REMOVE;
        });
        yield;
    }

    private async void unblur () {
        var effect = lock_screen.background_blur;
        var from = effect.radius;
        var started = GLib.get_monotonic_time ();
        Timeout.add (16, () => {
            var progress = double.min ((GLib.get_monotonic_time () - started) / (UNBLUR_MS * 1000.0), 1.0);
            // ease out
            effect.radius = (float) (from * (1 - (1 - Math.pow (1 - progress, 3))));
            if (progress >= 1.0) {
                unblur.callback ();
                return Source.REMOVE;
            }

            return Source.CONTINUE;
        });
        yield;
    }

    /** One file per monitor, named after where the monitor is in pixels */
    private bool capture (int monitor) {
        var display = wm.get_display ();
        var rect = display.get_monitor_geometry (monitor);
        var scale = display.get_monitor_scale (monitor);
        int width, height;
        float capture_scale;
        wm.stage.get_capture_final_size ({ rect.x, rect.y, rect.width, rect.height }, out width, out height, out capture_scale);

        var image = new Cairo.ImageSurface (Cairo.Format.ARGB32, width, height);
        try {
            wm.stage.paint_to_buffer (
                { rect.x, rect.y, rect.width, rect.height },
                capture_scale,
                image.get_data (),
                image.get_stride (),
                GLib.ByteOrder.HOST == GLib.ByteOrder.LITTLE_ENDIAN ? Cogl.PixelFormat.BGRA_8888_PRE : Cogl.PixelFormat.ARGB_8888_PRE,
                null,
                Clutter.PaintFlag.NO_CURSORS
            );
        } catch (Error e) {
            warning ("Cannot capture monitor %d: %s", monitor, e.message);
            return false;
        }

        var name = "frame-%dx%d.png".printf ((int) (rect.x * scale), (int) (rect.y * scale));
        var temporary = Path.build_filename (directory, "." + name);
        var final = Path.build_filename (directory, name);
        if (image.write_to_png (temporary) != Cairo.Status.SUCCESS) {
            warning ("Cannot write %s", temporary);
            return false;
        }

        // Readable by the user's session, which shows the same picture
        FileUtils.chmod (temporary, 0644);
        return FileUtils.rename (temporary, final) == 0;
    }

    private async bool hold () {
        try {
            var client = new SocketClient () { timeout = 5 };
            var connection = yield client.connect_async (new UnixSocketAddress (socket));
            yield connection.output_stream.write_all_async ("hold\n".data, Priority.DEFAULT, null, null);
            var reply = yield new DataInputStream (connection.input_stream).read_line_async ();
            if (reply == "ready") {
                return true;
            }

            warning ("The frame holder said: %s", reply ?? "nothing");
        } catch (Error e) {
            // Not installed, or not allowed: the login still works, with the console in between as before
            warning ("Cannot reach the frame holder: %s", e.message);
        }

        return false;
    }

    // --- at boot --------------------------------------------------------------------------------------------------

    /**
     * Puts the copy of the boot splash on each monitor of its size, and tells oculus-afterimage to end the splash once
     * a frame of this compositor's own is on the screen. Returns whether there was a splash to show.
     */
    private bool show_splash () {
        var display = wm.get_display ();
        var actors = new Clutter.Actor () { reactive = false };
        string[] paths = {};
        try {
            var dir = Dir.open (directory);
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (name.has_prefix ("boot-") && name.has_suffix (".png")) {
                    paths += Path.build_filename (directory, name);
                }
            }
        } catch (Error e) {
            // nothing was kept: there was no splash, or no helper
        }

        var taken = new bool[display.get_n_monitors ()];
        foreach (unowned var path in paths) {
            try {
                var pixbuf = new Gdk.Pixbuf.from_file (path);
                for (var monitor = 0; monitor < taken.length; monitor++) {
                    var rect = display.get_monitor_geometry (monitor);
                    var scale = display.get_monitor_scale (monitor);
                    // A turned or scaled-down picture would jump; the plain fade is better than that
                    if (taken[monitor] || pixbuf.width != (int) Math.round (rect.width * scale)
                        || pixbuf.height != (int) Math.round (rect.height * scale)) {
                        continue;
                    }

                    var frame = FrameActor.create (display, pixbuf);
                    frame.set_position (rect.x, rect.y);
                    frame.set_size (rect.width, rect.height);
                    actors.add_child (frame);
                    taken[monitor] = true;
                    break;
                }
            } catch (Error e) {
                warning ("Cannot show the splash %s: %s", path, e.message);
            }

            FileUtils.unlink (path);
        }

        if (actors.get_n_children () > 0) {
            overlay = actors;
            wm.stage.add_child (overlay);
            wm.stage.set_child_above_sibling (overlay, null);
            message ("Showing the boot splash");
            on_splash = true;
            timeout_id = Timeout.add_seconds (TIMEOUT_SECONDS, () => {
                timeout_id = 0;
                finish ();
                return Source.REMOVE;
            });

            display.window_created.connect (watch_for_login_window);
        }

        if (paths.length > 0 || SessionSettings.is_greeter ()) {
            ulong presented = 0;
            presented = wm.stage.after_paint.connect (() => {
                wm.stage.disconnect (presented);
                splash_done.begin ();
            });
        }

        return overlay != null;
    }

    private void watch_for_login_window (Meta.Display display, Meta.Window window) {
        // A window just created has no actor yet, so wait for the window itself
        window.shown.connect ((shown) => {
            // First boot shows an ordinary window (Initial Setup); the greeter says so itself (login_window_ready)
            if (shown.window_type == Meta.WindowType.NORMAL) {
                leave_splash ();
            }
        });
    }

    /** The login screen's window in the middle exists; the boot splash gives way to it once it is shown */
    [DBus (visible = false)]
    public void login_window_ready (Meta.Window window) {
        window.shown.connect (() => leave_splash ());
        if (window.mapped) {
            leave_splash ();
        }
    }

    private void leave_splash () {
        // Also reached by the lock screen's greeter inside a session, where there is no splash to leave
        if (!on_splash || overlay == null) {
            return;
        }

        on_splash = false;
        wm.get_display ().window_created.disconnect (watch_for_login_window);
        Timeout.add (BOOT_SETTLE_MS, () => {
            fade (BOOT_FADE_MS);
            return Source.REMOVE;
        });
    }

    private async void splash_done () {
        // Painted is not yet presented
        yield wait (100);
        try {
            var client = new SocketClient () { timeout = 5 };
            var connection = yield client.connect_async (new UnixSocketAddress (socket));
            yield connection.output_stream.write_all_async ("shown\n".data, Priority.DEFAULT, null, null);
        } catch (Error e) {
            // The splash ends by itself after a while
            warning ("Cannot reach the frame holder: %s", e.message);
        }
    }

    // --- session side ---------------------------------------------------------------------------------------------

    private void show_frame () {
        Dir dir;
        try {
            dir = Dir.open (directory);
        } catch (Error e) {
            return;
        }

        var display = wm.get_display ();
        overlay = new Clutter.Actor () { reactive = false };
        string? name;
        while ((name = dir.read_name ()) != null) {
            var parts = name.has_prefix ("frame-") && name.has_suffix (".png") ? name[6:name.length - 4].split ("x") : new string[0];
            if (parts.length != 2) {
                continue;
            }

            var path = Path.build_filename (directory, name);
            try {
                var pixbuf = new Gdk.Pixbuf.from_file (path);
                // The file names are in pixels; the stage is in logical pixels
                var monitor = display.get_monitor_index_for_rect ({ int.parse (parts[0]), int.parse (parts[1]), 1, 1 });
                var rect = display.get_monitor_geometry (monitor < 0 ? 0 : monitor);
                var frame = FrameActor.create (display, pixbuf);
                frame.set_position (rect.x, rect.y);
                frame.set_size (rect.width, rect.height);
                overlay.add_child (frame);
            } catch (Error e) {
                warning ("Cannot show the frame %s: %s", name, e.message);
            }

            // Whoever holds the screen has had its chance by now; a frame left behind would show up in a later session
            FileUtils.unlink (path);
        }

        if (overlay.get_n_children () == 0) {
            overlay = null;
            return;
        }

        // Above everything: the shell windows, the dock and the panel are all drawn behind it
        wm.stage.add_child (overlay);
        wm.stage.set_child_above_sibling (overlay, null);
        // Once on the stage: a transition of an actor that is not there does not start
        add_spinner (display);
        showing = true;
        message ("Showing the afterimage");
        timeout_id = Timeout.add_seconds (TIMEOUT_SECONDS, () => {
            timeout_id = 0;
            finish ();
            return Source.REMOVE;
        });

        // The helper may let go of the console now: our own frame is what is on screen
        release.begin ();
    }

    /** Where the login card was: something moves while the session starts, but only if it takes a moment */
    private void add_spinner (Meta.Display display) {
        var rect = display.get_monitor_geometry (display.get_primary_monitor ());
        var spinner = new Spinner () { opacity = 0 };
        spinner.set_size (SPINNER_SIZE, SPINNER_SIZE);
        spinner.set_position (rect.x + (rect.width - SPINNER_SIZE) / 2, rect.y + (rect.height - SPINNER_SIZE) / 2);
        spinner.set_pivot_point (0.5f, 0.5f);
        overlay.add_child (spinner);

        var turn = new Clutter.PropertyTransition ("rotation-angle-z") { duration = 900, repeat_count = -1 };
        turn.set_from_value (0.0);
        turn.set_to_value (360.0);
        turn.progress_mode = Clutter.AnimationMode.LINEAR;
        spinner.add_transition ("turn", turn);

        Timeout.add (SPINNER_DELAY_MS, () => {
            if (overlay != null) {
                spinner.save_easing_state ();
                spinner.set_easing_duration (200);
                spinner.opacity = 255;
                spinner.restore_easing_state ();
            }

            return Source.REMOVE;
        });
    }

    private class Spinner : CanvasActor {
        protected override void draw (Cairo.Context cr, int width, int height) {
            cr.set_operator (Cairo.Operator.CLEAR);
            cr.paint ();
            cr.set_operator (Cairo.Operator.OVER);
            cr.set_line_cap (Cairo.LineCap.ROUND);
            var radius = double.min (width, height) / 2 - 4;

            // A faint ring and a bright arc on it
            cr.set_line_width (3);
            cr.set_source_rgba (1, 1, 1, 0.25);
            cr.arc (width / 2.0, height / 2.0, radius, 0, 2 * Math.PI);
            cr.stroke ();

            cr.set_source_rgba (1, 1, 1, 0.95);
            cr.arc (width / 2.0, height / 2.0, radius, -Math.PI / 2, 0);
            cr.stroke ();
        }
    }

    private async void release () {
        // After a frame is presented, so the console does not come back for even one
        yield wait (100);
        try {
            var client = new SocketClient () { timeout = 5 };
            var connection = yield client.connect_async (new UnixSocketAddress (socket));
            yield connection.output_stream.write_all_async ("release\n".data, Priority.DEFAULT, null, null);
        } catch (Error e) {
            warning ("Cannot reach the frame holder: %s", e.message);
        }
    }

    /** True while the frame covers the screen. The dock waits for it to go; the top panel does not */
    [DBus (visible = false)]
    public bool covers_screen () {
        return showing;
    }

    /** Called when the panels have all been told to start. The frame goes once they have settled behind it. */
    [DBus (visible = false)]
    public void panels_started () {
        if (!showing || panels_ready) {
            return;
        }

        panels_ready = true;
        message ("Panels started, the afterimage goes in %u ms", SETTLE_MS);
        Timeout.add (SETTLE_MS, () => {
            fade (FADE_MS);
            return Source.REMOVE;
        });
    }

    /** A panel to start when the frame has gone */
    [DBus (visible = false)]
    public void start_after_frame (PanelWindow panel) {
        waiting_panels.append (panel);
    }

    private void fade (uint duration) {
        if (overlay == null) {
            finish ();
            return;
        }

        overlay.save_easing_state ();
        overlay.set_easing_duration (duration);
        overlay.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUAD);
        overlay.opacity = 0;
        overlay.restore_easing_state ();
        Timeout.add (duration + 20, () => {
            finish ();
            return Source.REMOVE;
        });
    }

    private void finish () {
        on_splash = false;

        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }

        if (overlay != null) {
            overlay.destroy ();
            overlay = null;
        }

        message ("The afterimage is gone");
        // Tells wingpanel to slide in the rest of the indicators
        showing = false;
        foreach (unowned var panel in waiting_panels) {
            panel.animate_start ();
        }

        waiting_panels = new SList<PanelWindow> ();
    }
}

/** A picture drawn as it is, ready from the first frame (a Meta.Background would load it in the background) */
private class Gala.FrameActor : Clutter.Actor {
    private Cogl.Pipeline pipeline;

    // Not throwing: a constructor that throws, called with an object initializer, is unreferenced twice
    private FrameActor (Cogl.Pipeline pipeline) {
        this.pipeline = pipeline;
    }

    public static FrameActor create (Meta.Display display, Gdk.Pixbuf source) throws Error {
        // Always with alpha, so the upload does not depend on the GPU taking 24-bit pixels
        var pixbuf = source.has_alpha ? source : source.add_alpha (false, 0, 0, 0);
        var ctx = Utils.get_clutter_backend_from_display (display).get_cogl_context ();

        Cogl.Texture texture = new Cogl.Texture2D.with_size (ctx, pixbuf.width, pixbuf.height);
        texture.set_components (Cogl.TextureComponents.RGBA);
        try {
            texture.allocate ();
        } catch {
            texture = new Cogl.Texture2DSliced.with_size (ctx, pixbuf.width, pixbuf.height, Cogl.TEXTURE_MAX_WASTE);
            texture.set_components (Cogl.TextureComponents.RGBA);
        }

        if (!texture.set_data (Cogl.PixelFormat.RGBA_8888, pixbuf.rowstride, pixbuf.get_pixels (), 0)) {
            throw new FileError.FAILED ("Cannot upload the frame");
        }

        var pipeline = new Cogl.Pipeline (ctx);
        pipeline.set_layer_texture (0, texture);
        pipeline.set_layer_filters (0, Cogl.PipelineFilter.LINEAR, Cogl.PipelineFilter.LINEAR);
        return new FrameActor (pipeline);
    }

    public override void paint_node (Clutter.PaintNode node, Clutter.PaintContext paint_context) {
        var box = get_allocation_box ();
        // Painted by hand, so the actor's opacity (every fade out) has to be applied by hand too; premultiplied alpha
        var opacity = get_paint_opacity ();
        var faded = pipeline.copy ();
        faded.set_color ({ opacity, opacity, opacity, opacity });

        var pipeline_node = new Clutter.PipelineNode (faded);
        node.add_child (pipeline_node);
        pipeline_node.add_rectangle ({ 0.0f, 0.0f, box.get_width (), box.get_height () });
    }
}
