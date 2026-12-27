/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: titlebar drawn by the compositor for server-side decorated windows.
 * Downstream only; see ServerDecorations.vala for why and the removal condition.
 *
 * Colours, radii and shadows follow the elementary GTK stylesheet (headerbar, windowcontrols, window.csd)
 * so a decorated Qt or SDL window sits next to native Pantheon windows without looking foreign.
 * All sizes are logical pixels: mutter lays windows out in logical coordinates and scales the result.
 */

public class Gala.ServerTitlebar : Gala.CanvasActor {
    public const int HEIGHT = 36;

    /** Set by the WindowManager; the Display binding has no show_window_menu to go through mutter. */
    public static unowned WindowMenuManager? window_menu_manager = null;

    private const int BUTTON_SIZE = 28;
    private const int ICON_SIZE = 16;
    private const int BUTTON_SPACING = 4;
    private const int PADDING = 6;
    private const double CORNER_RADIUS = 8;
    private const int64 DOUBLE_CLICK_MS = 400;

    public Meta.Window window { get; construct; }

    private Gala.Text title;
    private Gee.ArrayList<TitlebarButton> buttons = new Gee.ArrayList<TitlebarButton> ();
    private Clutter.Actor shadow;
    private RoundedCornersEffect? corners = null;
    private unowned Clutter.Actor? surface_actor = null;
    private bool attached = false;
    private bool connected = false;
    private int64 last_press_time = 0;
    /* What draw() last used besides the size, which the canvas watches itself */
    private int drawn_style = -1;
    private Gee.ArrayList<ResizeHandle> handles = new Gee.ArrayList<ResizeHandle> ();

    public ServerTitlebar (Meta.Window window) {
        Object (window: window, reactive: true);
    }

    construct {
        title = new Gala.Text () {
            ellipsize = Pango.EllipsizeMode.END,
            line_alignment = Pango.Alignment.CENTER,
            shadow_offset_y = 1,
            bold = true
        };
        add_child (title);

        foreach (var function in new Meta.ButtonFunction[] { CLOSE, MINIMIZE, MAXIMIZE }) {
            var button = new TitlebarButton (function);
            button.triggered.connect (on_button);
            buttons.add (button);
            add_child (button);
        }

        shadow = new Clutter.Actor ();

        foreach (var op in new Meta.GrabOp[] { RESIZING_N, RESIZING_S, RESIZING_E, RESIZING_W,
                                               RESIZING_NW, RESIZING_NE, RESIZING_SW, RESIZING_SE }) {
            handles.add (new ResizeHandle (window, op));
        }
        Drawing.StyleManager.get_instance ().notify["prefers-color-scheme"].connect (update);
    }

    private float get_window_scale () {
        var display = window.get_display ();
        return display.get_monitor_scale (Utils.get_window_monitor (window));
    }

    private static bool is_dark () {
        return Drawing.StyleManager.get_instance ().prefers_color_scheme == DARK;
    }

    private bool is_flush () {
        return window.is_fullscreen () || (window.maximized_horizontally && window.maximized_vertically);
    }

    /** Reserves the titlebar space in the window's frame and shows the bar. */
    public void attach () {
        attached = true;
        set_server_frame_inset (window, 0, 0, HEIGHT, 0);

        InternalUtils.wait_for_window_actor (window, (window_actor) => {
            if (!attached) {
                return;
            }

            if (get_parent () == null) {
                window_actor.add_child (this);
                // The shadow goes below the surface so it only shows around the frame
                window_actor.insert_child_below (shadow, null);
                foreach (var handle in handles) {
                    window_actor.add_child (handle);
                }
                shadow.add_effect (new ShadowEffect ("window", get_window_scale ()));
                surface_actor = null;
                for (var child = window_actor.get_first_child (); child != null; child = child.get_next_sibling ()) {
                    if (child != this && child != shadow) { // the only other child of a Wayland window actor is its surface
                        surface_actor = child;
                        break;
                    }
                }
            }

            if (!connected) {
                connected = true;
                window.size_changed.connect (update);
                window.position_changed.connect (update);
                window.notify["fullscreen"].connect (update);
                window.notify["title"].connect (update);
                window.notify["appears-focused"].connect (update);
                window.notify["maximized-horizontally"].connect (update);
                window.notify["maximized-vertically"].connect (update);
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
            window.notify["maximized-vertically"].disconnect (update);
        }

        var parent = get_parent ();
        if (parent != null) {
            parent.remove_child (this);
        }

        parent = shadow.get_parent ();
        if (parent != null) {
            parent.remove_child (shadow);
        }

        foreach (var handle in handles) {
            parent = handle.get_parent ();
            if (parent != null) {
                parent.remove_child (handle);
            }
        }

        if (corners != null && surface_actor != null) {
            surface_actor.remove_effect (corners);
        }
        corners = null;
        surface_actor = null;
    }

    private void update () {
        if (!attached) {
            return;
        }

        var flush = is_flush ();
        visible = !window.is_fullscreen ();
        shadow.visible = !flush;
        update_corners (flush);

        var frame = window.get_frame_rect ();
        var buffer = window.get_buffer_rect ();

        set_position (frame.x - buffer.x, frame.y - buffer.y);
        set_size (frame.width, HEIGHT);
        shadow.set_position (frame.x - buffer.x, frame.y - buffer.y);
        shadow.set_size (frame.width, frame.height);

        var can_resize = !flush && window.allows_resize ();
        foreach (var handle in handles) {
            handle.visible = can_resize;
            handle.place (frame.x - buffer.x, frame.y - buffer.y, frame.width, frame.height);
        }

        var dark = is_dark ();
        var focused = window.appears_focused;
        uint8 text_alpha = focused ? 255 : 128;
        title.color = dark ? Cogl.Color () { red = 255, green = 255, blue = 255, alpha = text_alpha }
                           : Cogl.Color () { red = 51, green = 51, blue = 51, alpha = text_alpha };
        title.shadow_color = dark ? Cogl.Color () { red = 0, green = 0, blue = 0, alpha = 170 }
                                  : Cogl.Color () { red = 255, green = 255, blue = 255, alpha = 128 };
        title.text = window.title ?? "";

        var layout = Meta.Prefs.get_button_layout ();
        float left = PADDING;
        float right = frame.width - PADDING;
        float top = (HEIGHT - BUTTON_SIZE) / 2;

        foreach (var button in buttons) {
            button.visible = false;
        }

        foreach (var function in layout.left_buttons) {
            var button = button_for (function);
            if (button != null) {
                button.visible = true;
                button.set_state (dark, focused, window.is_maximized ());
                button.set_position (left, top);
                left += BUTTON_SIZE + BUTTON_SPACING;
            }
        }

        // Right buttons are listed left to right in the layout; place them from the right edge
        for (int i = layout.right_buttons.length - 1; i >= 0; i--) {
            var button = button_for (layout.right_buttons[i]);
            if (button != null) {
                button.visible = true;
                button.set_state (dark, focused, window.is_maximized ());
                right -= BUTTON_SIZE;
                button.set_position (right, top);
                right -= BUTTON_SPACING;
            }
        }

        // Keep the title centred on the bar, but clear of the buttons on either side
        float inset = float.max (left - PADDING, frame.width - PADDING - right - BUTTON_SPACING);
        title.set_position (inset, (HEIGHT - title.height) / 2);
        title.width = float.max (frame.width - 2 * inset, 0);

        // Also runs for every step of a drag, where nothing that is drawn changes
        var style = (dark ? 1 : 0) | (flush ? 2 : 0);
        if (style != drawn_style) {
            drawn_style = style;
            content.invalidate ();
        }
    }

    /** Round the bottom of the client surface while floating; maximized and tiled windows stay square. */
    private void update_corners (bool flush) {
        if (surface_actor == null) {
            return;
        }

        if (flush) {
            if (corners != null) {
                surface_actor.remove_effect (corners);
                corners = null;
            }
        } else if (corners == null) {
            corners = new RoundedCornersEffect ((int) CORNER_RADIUS, get_window_scale ()) { round_top = false };
            surface_actor.add_effect (corners);
        }
    }

    protected override void draw (Cairo.Context cr, int width, int height) {
        cr.set_operator (Cairo.Operator.CLEAR);
        cr.paint ();
        cr.set_operator (Cairo.Operator.OVER);

        var dark = is_dark ();
        var radius = is_flush () ? 0.0 : CORNER_RADIUS;

        // headerbar { background-color: @color_primary; border-radius: 0.5rem 0.5rem 0 0 }
        cr.new_sub_path ();
        cr.arc (radius, radius, radius, Math.PI, 3 * Math.PI / 2);
        cr.arc (width - radius, radius, radius, 3 * Math.PI / 2, 0);
        cr.line_to (width, height);
        cr.line_to (0, height);
        cr.close_path ();
        if (dark) {
            cr.set_source_rgb (0x2a / 255.0, 0x2a / 255.0, 0x2a / 255.0);
        } else {
            cr.set_source_rgb (0xdf / 255.0, 0xdf / 255.0, 0xdf / 255.0);
        }
        cr.fill_preserve ();
        cr.save ();
        cr.clip ();

        // inset 0 1px 0 0 alpha(@highlight_color, 0.3) on the top edge, 0 -1px 0 0 alpha(.., 0.2) at the bottom
        cr.set_source_rgba (1, 1, 1, 0.3);
        cr.rectangle (0, 0, width, 1);
        cr.fill ();
        cr.set_source_rgba (1, 1, 1, 0.2);
        cr.rectangle (0, height - 2, width, 1);
        cr.fill ();

        // border-bottom: 1px solid @borders
        cr.set_source_rgba (0, 0, 0, dark ? 0.75 : 0.2);
        cr.rectangle (0, height - 1, width, 1);
        cr.fill ();
        cr.restore ();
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

        if (event.get_button () == Gdk.BUTTON_SECONDARY) {
            if (window_menu_manager != null) {
                window_menu_manager.show_window_menu (window, (int) ex, (int) ey);
            }
            return Clutter.EVENT_STOP;
        }

        if (event.get_button () != Gdk.BUTTON_PRIMARY) {
            return Clutter.EVENT_PROPAGATE;
        }

        foreach (var button in buttons) {
            float lx = 0, ly = 0;
            if (button.visible && button.transform_stage_point (ex, ey, out lx, out ly)
                && lx >= 0 && ly >= 0 && lx <= button.width && ly <= button.height) {
                return Clutter.EVENT_PROPAGATE; // the button's own click gesture needs the release
            }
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

    /**
     * An invisible strip just outside the frame (the client surface covers the inside), grabbing the pointer
     * for an edge or corner resize.
     */
    private class ResizeHandle : Clutter.Actor {
        private const int THICKNESS = 8;
        private const int CORNER = 16;

        public unowned Meta.Window window { get; construct; }
        public int op_value { get; construct; } // a Meta.GrabOp; the enum has no GType
        private Meta.GrabOp op { get { return (Meta.GrabOp) op_value; } }

        public ResizeHandle (Meta.Window window, Meta.GrabOp op) {
            Object (window: window, op_value: (int) op, reactive: true);
        }

        public void place (float x, float y, float w, float h) {
            float hx = x, hy = y, hw = w, hh = h;
            switch (op) {
                case RESIZING_N:
                    hx = x + CORNER; hy = y - THICKNESS; hw = w - 2 * CORNER; hh = THICKNESS;
                    break;
                case RESIZING_S:
                    hx = x + CORNER; hy = y + h; hw = w - 2 * CORNER; hh = THICKNESS;
                    break;
                case RESIZING_W:
                    hx = x - THICKNESS; hy = y + CORNER; hw = THICKNESS; hh = h - 2 * CORNER;
                    break;
                case RESIZING_E:
                    hx = x + w; hy = y + CORNER; hw = THICKNESS; hh = h - 2 * CORNER;
                    break;
                case RESIZING_NW:
                    hx = x - THICKNESS; hy = y - THICKNESS; hw = CORNER + THICKNESS; hh = CORNER + THICKNESS;
                    break;
                case RESIZING_NE:
                    hx = x + w - CORNER; hy = y - THICKNESS; hw = CORNER + THICKNESS; hh = CORNER + THICKNESS;
                    break;
                case RESIZING_SW:
                    hx = x - THICKNESS; hy = y + h - CORNER; hw = CORNER + THICKNESS; hh = CORNER + THICKNESS;
                    break;
                default: // RESIZING_SE
                    hx = x + w - CORNER; hy = y + h - CORNER; hw = CORNER + THICKNESS; hh = CORNER + THICKNESS;
                    break;
            }
            set_position (hx, hy);
            set_size (hw, hh);
        }

        public override bool button_press_event (Clutter.Event event) {
            if (event.get_button () != Gdk.BUTTON_PRIMARY) {
                return Clutter.EVENT_PROPAGATE;
            }

            var display = window.get_display ();
            var sprite = Utils.get_clutter_backend_from_display (display).get_pointer_sprite (display.get_compositor ().get_stage ());
            window.begin_grab_op (op, sprite, display.get_current_time (), null);
            return Clutter.EVENT_STOP;
        }
    }

    /** One of close, minimize and maximize, drawn like a symbolic icon in a windowcontrols button. */
    private class TitlebarButton : Gala.CanvasActor {
        public signal void triggered (int function); // a Meta.ButtonFunction; the enum has no GType

        public Meta.ButtonFunction function;

        private Clutter.ClickGesture click;
        private bool dark = false;
        private bool focused = true;
        private bool maximized = false;

        public TitlebarButton (Meta.ButtonFunction function) {
            Object (reactive: true);
            this.function = function;
            set_size (BUTTON_SIZE, BUTTON_SIZE);

            click = new Clutter.ClickGesture ();
            add_action (click);
            click.recognize.connect (() => triggered ((int) function));
            click.notify["pressed"].connect (() => content.invalidate ());
        }

        public void set_state (bool dark, bool focused, bool maximized) {
            if (this.dark == dark && this.focused == focused && this.maximized == maximized) {
                return;
            }

            this.dark = dark;
            this.focused = focused;
            this.maximized = maximized;
            content.invalidate ();
        }

        protected override void draw (Cairo.Context cr, int width, int height) {
            cr.set_operator (Cairo.Operator.CLEAR);
            cr.paint ();
            cr.set_operator (Cairo.Operator.OVER);

            // windowcontrols button:active { background: rgba(51, 51, 51, 0.15) }
            if (click.pressed) {
                cr.arc (width - 8.0, 8.0, 8.0, -Math.PI / 2, 0);
                cr.arc (width - 8.0, height - 8.0, 8.0, 0, Math.PI / 2);
                cr.arc (8.0, height - 8.0, 8.0, Math.PI / 2, Math.PI);
                cr.arc (8.0, 8.0, 8.0, Math.PI, 3 * Math.PI / 2);
                cr.close_path ();
                if (dark) {
                    cr.set_source_rgba (1, 1, 1, 0.15);
                } else {
                    cr.set_source_rgba (0.2, 0.2, 0.2, 0.15);
                }
                cr.fill ();
            }

            cr.translate ((width - ICON_SIZE) / 2.0, (height - ICON_SIZE) / 2.0);
            cr.set_line_width (2);
            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_join (Cairo.LineJoin.ROUND);

            // -gtk-icon-shadow: 0 1px, then the glyph itself
            cr.save ();
            cr.translate (0, 1);
            cr.set_source_rgba (dark ? 0 : 1, dark ? 0 : 1, dark ? 0 : 1, dark ? 0.67 : 0.5);
            draw_glyph (cr);
            cr.restore ();

            var alpha = focused ? 1.0 : 0.5;
            if (dark) {
                cr.set_source_rgba (1, 1, 1, alpha);
            } else {
                cr.set_source_rgba (0.2, 0.2, 0.2, alpha);
            }
            draw_glyph (cr);
        }

        /** Symbolic-style glyphs on a 16px grid. */
        private void draw_glyph (Cairo.Context cr) {
            switch (function) {
                case CLOSE:
                    cr.move_to (4, 4);
                    cr.line_to (12, 12);
                    cr.move_to (12, 4);
                    cr.line_to (4, 12);
                    break;
                case MINIMIZE:
                    cr.move_to (4, 11);
                    cr.line_to (12, 11);
                    break;
                default:
                    if (maximized) { // restore: arrows pointing at the centre
                        cr.move_to (10, 3);
                        cr.line_to (10, 6);
                        cr.line_to (13, 6);
                        cr.move_to (10, 6);
                        cr.line_to (14, 2);
                        cr.move_to (6, 13);
                        cr.line_to (6, 10);
                        cr.line_to (3, 10);
                        cr.move_to (6, 10);
                        cr.line_to (2, 14);
                    } else { // maximize: arrows pointing at the corners
                        cr.move_to (9, 3);
                        cr.line_to (13, 3);
                        cr.line_to (13, 7);
                        cr.move_to (13, 3);
                        cr.line_to (8.5, 7.5);
                        cr.move_to (7, 13);
                        cr.line_to (3, 13);
                        cr.line_to (3, 9);
                        cr.move_to (3, 13);
                        cr.line_to (7.5, 8.5);
                    }
                    break;
            }
            cr.stroke ();
        }
    }
}
