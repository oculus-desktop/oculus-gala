/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: lines drawn around windows by the compositor. Downstream only.
 */

/**
 * A line around a rectangle, rounded or square, made of thin actors so that a large window costs no large texture:
 * the two ends are drawn and the two sides are plain colour.
 */
public class Gala.WindowOutline : Clutter.Actor {
    private class End : Gala.CanvasActor {
        public bool bottom = false;
        public Drawing.Rgba color;
        public int thickness = 1;
        public int radius = 0;

        protected override void draw (Cairo.Context cr, int width, int height) {
            cr.set_operator (Cairo.Operator.CLEAR);
            cr.paint ();
            cr.set_operator (Cairo.Operator.OVER);

            if (bottom) {
                cr.translate (0, height);
                cr.scale (1, -1);
            }

            var half = thickness / 2.0;
            var r = radius > 0 ? radius + half : 0;
            var far = height + thickness;

            // Open towards the middle of the window: the sides carry the line on from there
            cr.move_to (half, far);
            if (r > 0) {
                cr.arc (half + r, half + r, r, Math.PI, 3 * Math.PI / 2);
                cr.arc (width - half - r, half + r, r, 3 * Math.PI / 2, 2 * Math.PI);
            } else {
                cr.line_to (half, half);
                cr.line_to (width - half, half);
            }
            cr.line_to (width - half, far);

            cr.set_line_width (thickness);
            cr.set_source_rgba (color.r, color.g, color.b, color.a);
            cr.stroke ();
        }
    }

    private End top_end = new End ();
    private End bottom_end = new End () { bottom = true };
    private Clutter.Actor left_side = new Clutter.Actor ();
    private Clutter.Actor right_side = new Clutter.Actor ();

    construct {
        add_child (top_end);
        add_child (bottom_end);
        add_child (left_side);
        add_child (right_side);
    }

    /**
     * Draws the line around a rectangle of the parent: outside it, or just inside when there is no room outside.
     * `radius` is that of the rectangle's own corners.
     */
    public void place (
        float x, float y, float width, float height, Drawing.Rgba color, int thickness, int radius, bool inside = false
    ) {
        var grow = inside ? 0 : thickness;
        set_position (x - grow, y - grow);
        set_size (width + 2 * grow, height + 2 * grow);

        var w = width + 2 * grow;
        var h = height + 2 * grow;
        var end = float.min ((int) radius + thickness, h / 2);

        foreach (var part in new End[] { top_end, bottom_end }) {
            part.color = color;
            part.thickness = thickness;
            part.radius = inside ? int.max (radius - thickness, 0) : radius;
            part.set_size (w, end);
            part.content.invalidate ();
        }
        top_end.set_position (0, 0);
        bottom_end.set_position (0, h - end);

        var side_height = float.max (h - 2 * end, 0);
        var cogl = color.to_cogl ();
        left_side.background_color = cogl;
        left_side.set_position (0, end);
        left_side.set_size (thickness, side_height);
        right_side.background_color = cogl;
        right_side.set_position (w - thickness, end);
        right_side.set_size (thickness, side_height);
    }
}

/**
 * The accent border of the focused window under Tokyo, around any window, decorated by us or by itself.
 */
public class Gala.FocusBorder : GLib.Object {
    public const int THICKNESS = 2;

    public Meta.Display display { get; construct; }

    /** The window the border is around, if it is shown */
    public Meta.Window? window { get; private set; default = null; }

    private WindowOutline? outline = null;

    public FocusBorder (Meta.Display display) {
        Object (display: display);
    }

    construct {
        display.notify["focus-window"].connect (update);
        unowned var style = Drawing.StyleManager.get_instance ();
        style.theme_changed.connect (update);
        style.notify["prefers-color-scheme"].connect (update);
    }

    /** Windows of the desktop itself, menus and tooltips have no border. */
    public static bool wants_border (Meta.Window window) {
        switch (window.window_type) {
            case NORMAL:
            case DIALOG:
            case MODAL_DIALOG:
                unowned var shell_clients = ShellClientsManager.get_instance ();
                return !window.is_fullscreen () && (shell_clients == null || !shell_clients.is_shell_window (window));
            default:
                return false;
        }
    }

    private void update () {
        unowned var focused = display.focus_window;
        var style = Drawing.StyleManager.get_instance ();
        if (style.theme != TOKYO) {
            focused = null;
        }

        if (focused != window) {
            forget ();
            window = focused;

            if (window != null) {
                window.size_changed.connect (place);
                window.position_changed.connect (place);
                window.notify["fullscreen"].connect (place);
                window.notify["maximized-horizontally"].connect (place);
                window.notify["maximized-vertically"].connect (place);
                window.unmanaged.connect (forget);
            }
        }

        place ();
    }

    private void forget () {
        if (window != null) {
            window.size_changed.disconnect (place);
            window.position_changed.disconnect (place);
            window.notify["fullscreen"].disconnect (place);
            window.notify["maximized-horizontally"].disconnect (place);
            window.notify["maximized-vertically"].disconnect (place);
            window.unmanaged.disconnect (forget);
            window = null;
        }

        if (outline != null) {
            outline.get_parent ()?.remove_child (outline);
            outline = null;
        }
    }

    private void place () {
        if (window == null) {
            return;
        }

        // A new window has no actor until it is mapped, and its first size change brings us back
        unowned var actor = (Meta.WindowActor?) window.get_compositor_private ();
        if (actor == null) {
            return;
        }

        if (!wants_border (window)) {
            if (outline != null) {
                outline.visible = false;
            }
            return;
        }

        if (outline == null) {
            outline = new WindowOutline ();
            actor.add_child (outline);
        }
        outline.visible = true;

        var style = Drawing.StyleManager.get_instance ();
        var dark = style.prefers_color_scheme == DARK;
        var frame = window.get_frame_rect ();
        var buffer = window.get_buffer_rect ();

        outline.place (
            frame.x - buffer.x, frame.y - buffer.y, frame.width, frame.height,
            Drawing.Accent.tokyo (style.accent_name, dark), THICKNESS, 0,
            window.maximized_horizontally || window.maximized_vertically
        );
    }
}
