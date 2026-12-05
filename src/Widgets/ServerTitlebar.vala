/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: titlebar drawn by the compositor for server-side decorated windows.
 * Downstream only; see ServerDecorations.vala for why and the removal condition.
 */

public class Gala.ServerTitlebar : Clutter.Actor {
    private const int HEIGHT = 36;
    private const int BUTTON_SIZE = 16;
    private const int BUTTON_SPACING = 8;
    private const int PADDING = 10;
    private const int64 DOUBLE_CLICK_MS = 400;

    public Meta.Window window { get; construct; }

    private Gala.Text title;
    private Gee.ArrayList<TitlebarButton> buttons = new Gee.ArrayList<TitlebarButton> ();
    private bool attached = false;
    private bool connected = false;
    private int64 last_press_time = 0;

    public ServerTitlebar (Meta.Window window) {
        Object (window: window, reactive: true);
    }

    construct {
        title = new Gala.Text () {
            ellipsize = Pango.EllipsizeMode.END,
            line_alignment = Pango.Alignment.CENTER
        };
        add_child (title);

        foreach (var function in new Meta.ButtonFunction[] { Meta.ButtonFunction.CLOSE, Meta.ButtonFunction.MINIMIZE, Meta.ButtonFunction.MAXIMIZE }) {
            var button = new TitlebarButton (function, BUTTON_SIZE);
            button.triggered.connect (on_button);
            buttons.add (button);
            add_child (button);
        }
    }

    private float get_window_scale () {
        var display = window.get_display ();
        return display.get_monitor_scale (window.get_monitor ());
    }

    private int get_height_px () {
        return (int) Math.ceilf (HEIGHT * get_window_scale ());
    }

    /** Reserves the titlebar space in the window's frame and shows the bar. */
    public void attach () {
        attached = true;
        set_server_frame_inset (window, 0, 0, get_height_px (), 0);

        InternalUtils.wait_for_window_actor (window, (window_actor) => {
            if (!attached) {
                return;
            }

            if (get_parent () == null) {
                window_actor.add_child (this);
            }

            if (!connected) {
                connected = true;
                window.size_changed.connect (update);
                window.position_changed.connect (update);
                window.notify["fullscreen"].connect (update);
                window.notify["title"].connect (update);
                window.notify["appears-focused"].connect (update);
                window.notify["maximized-horizontally"].connect (update);
            }

            update ();
        });
    }

    public void detach () {
        attached = false;
        if (connected) {
            connected = false;
            window.size_changed.disconnect (update);
            window.position_changed.disconnect (update);
            window.notify["fullscreen"].disconnect (update);
            window.notify["title"].disconnect (update);
            window.notify["appears-focused"].disconnect (update);
            window.notify["maximized-horizontally"].disconnect (update);
        }

        var parent = get_parent ();
        if (parent != null) {
            parent.remove_child (this);
        }
    }

    private void update () {
        if (!attached) {
            return;
        }

        visible = !window.is_fullscreen ();

        var scale = get_window_scale ();
        var frame = window.get_frame_rect ();
        var buffer = window.get_buffer_rect ();
        var height = get_height_px ();

        set_position (frame.x - buffer.x, frame.y - buffer.y);
        set_size (frame.width, height);

        var focused = window.appears_focused;
        background_color = focused ? Cogl.Color () { red = 232, green = 232, blue = 232, alpha = 255 }
                                   : Cogl.Color () { red = 246, green = 246, blue = 246, alpha = 255 };
        title.color = focused ? Cogl.Color () { red = 40, green = 40, blue = 40, alpha = 255 }
                              : Cogl.Color () { red = 130, green = 130, blue = 130, alpha = 255 };
        title.text = window.title ?? "";

        var layout = Meta.Prefs.get_button_layout ();
        float left = PADDING * scale;
        float right = frame.width - PADDING * scale;
        float button_px = BUTTON_SIZE * scale;
        float spacing = BUTTON_SPACING * scale;

        foreach (var button in buttons) {
            button.visible = false;
        }

        foreach (var function in layout.left_buttons) {
            var button = button_for (function);
            if (button != null) {
                button.visible = true;
                button.set_scale_factor (scale);
                button.set_position (left, (height - button_px) / 2);
                left += button_px + spacing;
            }
        }

        // Right buttons are listed left to right in the layout; place them from the right edge
        for (int i = layout.right_buttons.length - 1; i >= 0; i--) {
            var button = button_for (layout.right_buttons[i]);
            if (button != null) {
                button.visible = true;
                button.set_scale_factor (scale);
                right -= button_px;
                button.set_position (right, (height - button_px) / 2);
                right -= spacing;
            }
        }

        float title_x = left;
        float title_width = float.max (right - left, 0);
        title.set_position (title_x, (height - title.height) / 2);
        title.width = title_width;
    }

    private TitlebarButton? button_for (Meta.ButtonFunction function) {
        foreach (var button in buttons) {
            if (button.function == function) {
                return button;
            }
        }
        return null;
    }

    private void on_button (int button_function) {
        var time = window.get_display ().get_current_time ();
        switch ((Meta.ButtonFunction) button_function) {
            case CLOSE:
                window.delete (time);
                break;
            case MINIMIZE:
                window.minimize ();
                break;
            case MAXIMIZE:
                toggle_maximize ();
                break;
            default:
                break;
        }
    }

    private void toggle_maximize () {
        if (window.is_maximized ()) {
            window.unmaximize ();
        } else {
            window.maximize ();
        }
    }

    public override bool button_press_event (Clutter.Event event) {
        float ex, ey;
        event.get_coords (out ex, out ey);
        foreach (var button in buttons) {
            float lx = 0, ly = 0;
            if (button.visible && button.transform_stage_point (ex, ey, out lx, out ly)
                && lx >= 0 && ly >= 0 && lx <= button.width && ly <= button.height) {
                return Clutter.EVENT_PROPAGATE; // the button's own click gesture needs the release
            }
        }

        if (event.get_button () != Gdk.BUTTON_PRIMARY) {
            return Clutter.EVENT_PROPAGATE;
        }

        var now = GLib.get_monotonic_time () / 1000;
        if (now - last_press_time < DOUBLE_CLICK_MS) {
            last_press_time = 0;
            toggle_maximize ();
            return Clutter.EVENT_STOP;
        }
        last_press_time = now;

        var display = window.get_display ();
        var sprite = Utils.get_clutter_backend_from_display (display).get_pointer_sprite (display.get_compositor ().get_stage ());
        window.begin_grab_op (Meta.GrabOp.MOVING, sprite, display.get_current_time (), null);
        return Clutter.EVENT_STOP;
    }

    /** One of close, minimize and maximize. */
    private class TitlebarButton : Clutter.Actor {
        public signal void triggered (int function); // a Meta.ButtonFunction; the enum has no GType

        public Meta.ButtonFunction function;
        public int base_size;

        private Clutter.Text glyph;

        public TitlebarButton (Meta.ButtonFunction function, int base_size) {
            Object (reactive: true);
            this.function = function;
            this.base_size = base_size;

            glyph = new Clutter.Text ();
            glyph.text = function == Meta.ButtonFunction.CLOSE ? "×" : (function == Meta.ButtonFunction.MINIMIZE ? "–" : "+");
            glyph.color = Cogl.Color () { red = 60, green = 60, blue = 60, alpha = 255 };
            add_child (glyph);

            background_color = function == Meta.ButtonFunction.CLOSE
                ? Cogl.Color () { red = 237, green = 106, blue = 94, alpha = 255 }
                : Cogl.Color () { red = 190, green = 190, blue = 190, alpha = 255 };

            var click = new Clutter.ClickGesture ();
            add_action (click);
            click.recognize.connect (() => triggered ((int) function));
        }

        public void set_scale_factor (float scale) {
            float size = base_size * scale;
            set_size (size, size);
            var rounded = new RoundedCornersEffect ((int) (size / 2), scale);
            remove_effect_by_name ("rounded");
            add_effect_with_name ("rounded", rounded);
            glyph.set_position ((size - glyph.width) / 2, (size - glyph.height) / 2);
        }
    }
}
