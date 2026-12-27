/*
* SPDX-License-Identifier: GPL-3.0-or-later
* SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

public class Gala.BlurManager : Object {
    private struct BlurData {
        Clutter.Actor actor;
        BackgroundBlurEffect blur_effect;
        uint left;
        uint right;
        uint top;
        uint bottom;
        uint clip_radius;
    }

    private const int BLUR_RADIUS = 12;

    private static BlurManager instance;

    public static void init (WindowManager wm) {
        if (instance != null) {
            return;
        }

        instance = new BlurManager (wm);
    }

    public static unowned BlurManager? get_instance () {
        return instance;
    }

    public WindowManager wm { get; construct; }

    public uint n_blurred_windows { get { return blurred_windows.length; } }

    private GLib.HashTable<Meta.Window, BlurData?> blurred_windows = new GLib.HashTable<Meta.Window, BlurData?> (null, null);

    private BlurManager (WindowManager wm) {
        Object (wm: wm);
    }

    construct {
        // Oculus: no background blur while Game Mode is active (restored afterwards)
        GameMode.get_default ().notify["active"].connect (sync_game_mode);
        update_native_blur ();
    }

    /**
     * Blur that clients ask for with ext-background-effect-v1 is drawn by mutter. Give it the look of our own
     * blur (the dock, panels and notifications ask for that with the Pantheon shell protocol), and turn it off in
     * Game Mode like ours.
     */
    private void update_native_blur () {
        var radius = GameMode.get_default ().active ? 0.0f : (float) BLUR_RADIUS;
        wm.get_display ().get_compositor ().set_background_blur_params (radius, 1.0f, 0.0f);
    }

    private void sync_game_mode () {
        update_native_blur ();

        var visible = !GameMode.get_default ().active;
        blurred_windows.foreach ((window, data) => {
            data.actor.visible = visible;
        });
    }

    /**
     * Blurs the given region of the given window.
     */
    public void add_blur (Meta.Window window, uint left, uint right, uint top, uint bottom, uint clip_radius) {
        unowned var window_actor = (Meta.WindowActor) window.get_compositor_private ();
        if (window_actor == null) {
            critical ("Cannot blur actor: Actor is null");
            return;
        }

        var blur_data = blurred_windows[window];
        if (blur_data == null) {
            var blur_effect = new BackgroundBlurEffect (BLUR_RADIUS, (int) clip_radius, 1.0f);

            var blurred_actor = new Clutter.Actor () {
                visible = !GameMode.get_default ().active
            };
            blurred_actor.add_effect (blur_effect);
            window_actor.insert_child_below (blurred_actor, null);

            blur_data = { blurred_actor, blur_effect, left, right, top, bottom, clip_radius };
            blurred_windows[window] = blur_data;

            window.size_changed.connect (on_size_changed);
            window.unmanaged.connect (remove_blur);
        }

        var buffer_rect = window.get_buffer_rect ();
        var frame_rect = window.get_frame_rect ();
        var x_shadow_size = frame_rect.x - buffer_rect.x;
        var y_shadow_size = frame_rect.y - buffer_rect.y;

        var monitor_scale = Utils.get_ui_scaling_factor (window.display, Utils.get_window_monitor (window));
        var inverse_monitor_scale = 1.0f / monitor_scale;

        blur_data.actor.set_position (
            Utils.scale_to_int (x_shadow_size, inverse_monitor_scale) + left,
            Utils.scale_to_int (y_shadow_size, inverse_monitor_scale) + top
        );
        blur_data.actor.set_size (
            Utils.scale_to_int (frame_rect.width, inverse_monitor_scale) - left - right,
            Utils.scale_to_int (frame_rect.height, inverse_monitor_scale) - top - bottom
        );
    }

    public void remove_blur (Meta.Window window) {
        var blur_data = blurred_windows[window];
        if (blur_data == null) {
            return;
        }

        window.size_changed.disconnect (on_size_changed);
        window.unmanaged.disconnect (remove_blur);

        var actor = blur_data.actor;
        actor.remove_effect (blur_data.blur_effect);

        unowned var parent = actor.get_parent ();
        if (parent != null) {
            parent.remove_child (actor);
        }

        blurred_windows.remove (window);
    }

    private void on_size_changed (Meta.Window window) {
        var blur_data = blurred_windows[window];
        if (blur_data == null) {
            return;
        }

        add_blur (window, blur_data.left, blur_data.right, blur_data.top, blur_data.bottom, blur_data.clip_radius);
    }
}
