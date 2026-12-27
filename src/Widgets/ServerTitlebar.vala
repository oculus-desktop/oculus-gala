/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: titlebar drawn by the compositor for server-side decorated windows.
 * Downstream only; see ServerDecorations.vala for why and the removal condition.
 *
 * Colours, radii and shadows follow the elementary GTK stylesheet (headerbar, windowcontrols, window.csd) under
 * each theme, see TitlebarStyle.vala, so a decorated Qt or SDL window sits next to native windows without looking
 * foreign.
 * All sizes are logical pixels: mutter lays windows out in logical coordinates and scales the result.
 */

public class Gala.ServerTitlebar : Gala.CanvasActor {
    public const int HEIGHT = 36;

    /** Set by the WindowManager; the Display binding has no show_window_menu to go through mutter. */
    public static unowned WindowMenuManager? window_menu_manager = null;

    private const int BUTTON_SIZE = 26;
    private const int ICON_SIZE = 16;
    private const int BUTTON_SPACING = 6;
    private const int PADDING = 6;
    private const int BLUR_RADIUS = 12;
    private const int64 DOUBLE_CLICK_MS = 400;

    public Meta.Window window { get; construct; }

    private Gala.Text title;
    private Gee.ArrayList<TitlebarButton> buttons = new Gee.ArrayList<TitlebarButton> ();
    private Clutter.Actor shadow;
    private ShadowEffect? shadow_effect = null;
    private Clutter.Actor blur;
    private BackgroundBlurEffect? blur_effect = null;
    private WindowOutline outline = new WindowOutline ();
    private TitlebarStyle style;
    private RoundedCornersEffect? corners = null;
    private unowned Clutter.Actor? surface_actor = null;
    private bool attached = false;
    private bool connected = false;
    private int64 last_press_time = 0;
    /* What draw() last used besides the size, which the canvas watches itself */
    private string drawn_style = "";
    private Gee.ArrayList<ResizeHandle> handles = new Gee.ArrayList<ResizeHandle> ();

    public ServerTitlebar (Meta.Window window) {
        Object (window: window, reactive: true);
    }

    construct {
        title = new Gala.Text () {
            ellipsize = Pango.EllipsizeMode.END,
            line_alignment = Pango.Alignment.CENTER,
            shadow_offset_y = 1,
            system_size = true,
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
        blur = new Clutter.Actor () { visible = false };

        foreach (var op in new Meta.GrabOp[] { RESIZING_N, RESIZING_S, RESIZING_E, RESIZING_W,
                                               RESIZING_NW, RESIZING_NE, RESIZING_SW, RESIZING_SE }) {
            handles.add (new ResizeHandle (window, op));
        }
    }

    private float get_window_scale () {
        var display = window.get_display ();
        return display.get_monitor_scale (Utils.get_window_monitor (window));
    }

    /** Maximized or tiled to a side of the screen, where GTK squares the corners too. */
    private bool is_flush () {
        return window.is_fullscreen () || window.maximized_horizontally || window.maximized_vertically;
    }

    private bool is_maximized () {
        return window.is_fullscreen () || (window.maximized_horizontally && window.maximized_vertically);
    }

    private TitlebarStyle current_style () {
        var style_manager = Drawing.StyleManager.get_instance ();
        return TitlebarStyle.create (
            style_manager.theme, style_manager.prefers_color_scheme == DARK, window.appears_focused,
            style_manager.high_contrast, style_manager.accent_name
        );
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
                window_actor.insert_child_above (blur, shadow);
                window_actor.add_child (outline);
                foreach (var handle in handles) {
                    window_actor.add_child (handle);
                }
                shadow_effect = new ShadowEffect ("window", get_window_scale ()) { border_radius = 6 };
                shadow.add_effect (shadow_effect);
                surface_actor = null;
                for (var child = window_actor.get_first_child (); child != null; child = child.get_next_sibling ()) {
                    if (child != this && child != shadow && child != blur && child != outline
                        && !(child is ResizeHandle) && !(child is WindowOutline)) { // the only other child of a Wayland window actor is its surface
                        surface_actor = child;
                        // It may be gone before the decoration object is, as the client goes away
                        child.destroy.connect (on_surface_destroyed);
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
                unowned var style_manager = Drawing.StyleManager.get_instance ();
                style_manager.theme_changed.connect (update);
                style_manager.notify["prefers-color-scheme"].connect (update);
                GameMode.get_default ().notify["active"].connect (update);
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
            unowned var style_manager = Drawing.StyleManager.get_instance ();
            style_manager.theme_changed.disconnect (update);
            style_manager.notify["prefers-color-scheme"].disconnect (update);
            GameMode.get_default ().notify["active"].disconnect (update);
        }

        var parent = get_parent ();
        if (parent != null) {
            parent.remove_child (this);
        }

        foreach (var actor in new Clutter.Actor[] { shadow, blur, outline }) {
            parent = actor.get_parent ();
            if (parent != null) {
                parent.remove_child (actor);
            }
        }
        shadow.clear_effects ();
        blur.clear_effects ();
        shadow_effect = null;
        blur_effect = null;

        foreach (var handle in handles) {
            parent = handle.get_parent ();
            if (parent != null) {
                parent.remove_child (handle);
            }
        }

        if (surface_actor != null) {
            surface_actor.destroy.disconnect (on_surface_destroyed);
            if (corners != null) {
                surface_actor.remove_effect (corners);
            }
        }
        corners = null;
        surface_actor = null;
    }

    private void on_surface_destroyed () {
        surface_actor = null;
        corners = null;
    }

    private void update () {
        if (!attached) {
            return;
        }

        style = current_style ();
        var flush = is_flush ();
        visible = !window.is_fullscreen ();
        shadow.visible = !is_maximized ();
        shadow_effect.shadow_opacity = style.shadow_opacity;
        shadow.queue_redraw ();
        update_corners (flush);

        var frame = window.get_frame_rect ();
        var buffer = window.get_buffer_rect ();
        float x = frame.x - buffer.x;
        float y = frame.y - buffer.y;

        set_position (x, y);
        // One row over the content, where a header bar draws the line under it
        set_size (frame.width, HEIGHT + 1);
        shadow.set_position (x, y);
        shadow.set_size (frame.width, frame.height);
        update_blur (flush, x, y, frame.width);

        outline.visible = !is_maximized ();
        outline.place (x, y, frame.width, frame.height, style.outline, 1, flush ? 0 : style.corner_radius);

        var can_resize = !flush && window.allows_resize ();
        foreach (var handle in handles) {
            handle.visible = can_resize;
            handle.place (x, y, frame.width, frame.height);
        }

        var focused = window.appears_focused;
        // As a header bar in the background, the title keeps its colour and only the controls fade
        title.color = style.text.to_cogl ();
        title.shadow_color = style.text_shadow.to_cogl ();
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
            if (button != null && offers (function)) {
                button.visible = true;
                button.set_state (style, focused, window.is_maximized ());
                button.set_position (left, top);
                left += BUTTON_SIZE + BUTTON_SPACING;
            }
        }

        // Right buttons are listed left to right in the layout; place them from the right edge
        for (int i = layout.right_buttons.length - 1; i >= 0; i--) {
            var button = button_for (layout.right_buttons[i]);
            if (button != null && offers (layout.right_buttons[i])) {
                button.visible = true;
                button.set_state (style, focused, window.is_maximized ());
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
        unowned var style_manager = Drawing.StyleManager.get_instance ();
        var drawn = "%d %d %d %d %d %d %s".printf (
            (int) style_manager.theme, (int) style_manager.prefers_color_scheme, (int) focused,
            (int) style_manager.high_contrast, (int) flush, (int) GameMode.get_default ().active,
            style_manager.accent_name
        );
        if (drawn != drawn_style) {
            drawn_style = drawn;
            content.invalidate ();
        }
    }

    /** No maximize button on a window that can't be resized. */
    private bool offers (Meta.ButtonFunction function) {
        return function != MAXIMIZE || window.can_maximize () || window.is_maximized ();
    }

    /** The accent stained glass is see-through, over what is behind the window, blurred. */
    private void update_blur (bool flush, float x, float y, float width) {
        blur.visible = style.blur && visible && !GameMode.get_default ().active;
        if (!blur.visible) {
            return;
        }

        var radius = flush ? 0 : style.corner_radius;
        if (blur_effect == null || blur_effect.clip_radius != radius) {
            blur.clear_effects ();
            blur_effect = new BackgroundBlurEffect (BLUR_RADIUS, radius, 1.0f);
            blur.add_effect (blur_effect);
        }

        blur.set_position (x, y);
        // Reaches under the content, so that only the top corners show as rounded
        blur.set_size (width, HEIGHT + radius);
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
            // The effect itself squares them under Tokyo
            corners = new RoundedCornersEffect (6, get_window_scale ()) { round_top = false };
            surface_actor.add_effect (corners);
        }
    }

    protected override void draw (Cairo.Context cr, int width, int height) {
        cr.set_operator (Cairo.Operator.CLEAR);
        cr.paint ();
        cr.set_operator (Cairo.Operator.OVER);

        if (!attached) {
            return;
        }

        var background = style.background;
        if (GameMode.get_default ().active) {
            background.a = 1;
        }

        var radius = is_flush () ? 0.0 : (double) style.corner_radius;
        height = HEIGHT;

        cr.new_sub_path ();
        cr.arc (radius, radius, radius, Math.PI, 3 * Math.PI / 2);
        cr.arc (width - radius, radius, radius, 3 * Math.PI / 2, 0);
        cr.line_to (width, height);
        cr.line_to (0, height);
        cr.close_path ();
        set_source (cr, background);
        cr.fill_preserve ();
        cr.save ();
        cr.clip ();

        var sheen = new Cairo.Pattern.linear (0, 0, 0, height);
        sheen.add_color_stop_rgba (0, style.gradient_top.r, style.gradient_top.g, style.gradient_top.b, style.gradient_top.a);
        sheen.add_color_stop_rgba (
            1, style.gradient_bottom.r, style.gradient_bottom.g, style.gradient_bottom.b, style.gradient_bottom.a
        );
        cr.set_source (sheen);
        cr.paint ();

        set_source (cr, style.highlight_side);
        cr.rectangle (0, 1, 1, height - 2);
        cr.rectangle (width - 1, 1, 1, height - 2);
        cr.fill ();
        set_source (cr, style.highlight_top);
        cr.rectangle (0, 0, width, 1);
        cr.fill ();
        set_source (cr, style.highlight_bottom);
        cr.rectangle (0, height - 1, width, 1);
        cr.fill ();
        cr.restore ();

        set_source (cr, style.separator);
        cr.rectangle (0, HEIGHT, width, 1);
        cr.fill ();
        // The bar's drop shadow onto the content
        cr.set_source_rgba (0, 0, 0, 0.1);
        cr.rectangle (0, HEIGHT, width, 1);
        cr.fill ();
    }

    private static void set_source (Cairo.Context cr, Drawing.Rgba color) {
        cr.set_source_rgba (color.r, color.g, color.b, color.a);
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
        // A gesture is recognised outside the event it came from, where there is no current time to ping the window with
        var time = window.get_display ().get_current_time_roundtrip ();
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

    /** One of close, minimize and maximize: a symbolic icon of the icon theme in a windowcontrols button. */
    private class TitlebarButton : Gala.CanvasActor {
        public signal void triggered (int function); // a Meta.ButtonFunction; the enum has no GType

        public Meta.ButtonFunction function;

        private Clutter.ClickGesture click;
        private TitlebarStyle style;
        private bool hovered = false;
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

        public void set_state (TitlebarStyle style, bool focused, bool maximized) {
            this.style = style;
            this.focused = focused;
            this.maximized = maximized;
            content.invalidate ();
        }

        public override bool enter_event (Clutter.Event event) {
            hovered = true;
            content.invalidate ();
            return Clutter.EVENT_PROPAGATE;
        }

        public override bool leave_event (Clutter.Event event) {
            hovered = false;
            content.invalidate ();
            return Clutter.EVENT_PROPAGATE;
        }

        private string icon_name () {
            switch (function) {
                case CLOSE:
                    return "window-close-symbolic";
                case MINIMIZE:
                    return "window-minimize-symbolic";
                default:
                    return maximized ? "window-restore-symbolic" : "window-maximize-symbolic";
            }
        }

        protected override void draw (Cairo.Context cr, int width, int height) {
            cr.set_operator (Cairo.Operator.CLEAR);
            cr.paint ();
            cr.set_operator (Cairo.Operator.OVER);

            var close = function == CLOSE;
            var icon_color = style.text.fade (focused ? 1 : 0.5);

            if (click.pressed || hovered) {
                var background = close ? style.close_hover : (click.pressed ? style.pressed : style.hover);
                Drawing.Utilities.cairo_rounded_rectangle (cr, 0, 0, width, height, style.button_radius);
                set_source (cr, background);
                cr.fill ();
                if (close) {
                    icon_color = style.close_hover_icon;
                }
            }

            var scale = get_resource_scale ();
            var icon = load_icon (icon_name (), (int) Math.ceilf (ICON_SIZE * scale));
            if (icon == null) {
                return;
            }

            var x = (width - ICON_SIZE) / 2;
            var y = (height - ICON_SIZE) / 2;
            // -gtk-icon-shadow: 0 1px, then the icon itself
            if (!(hovered && close)) {
                paint_icon (cr, icon, x, y + 1, scale, style.text_shadow);
            }
            paint_icon (cr, icon, x, y, scale, icon_color);
        }

        private static void paint_icon (
            Cairo.Context cr, Gdk.Pixbuf icon, int x, int y, float scale, Drawing.Rgba color
        ) {
            cr.save ();
            cr.translate (x, y);
            cr.scale (1 / scale, 1 / scale);
            // The icon's shape, in the colour asked for
            cr.push_group ();
            Gdk.cairo_set_source_pixbuf (cr, icon, 0, 0);
            cr.paint ();
            var shape = cr.pop_group ();
            set_source (cr, color);
            cr.mask (shape);
            cr.restore ();
        }

        private static Gtk.IconTheme? icon_theme = null;

        private static Gdk.Pixbuf? load_icon (string name, int pixels) {
            if (icon_theme == null) {
                icon_theme = new Gtk.IconTheme () { theme_name = "elementary" };
            }

            // Looking up an icon no theme has, not even image-missing, never returns (see Gala.Icon)
            if (!icon_theme.has_icon (name)) {
                return null;
            }

            var file = icon_theme.lookup_icon (name, null, pixels, 1, NONE, 0).file;
            if (file == null) {
                return null;
            }

            try {
                return new Gdk.Pixbuf.from_stream_at_scale (file.read (), pixels, pixels, true);
            } catch (Error e) {
                warning ("Could not load the titlebar icon %s: %s", name, e.message);
                return null;
            }
        }
    }
}
