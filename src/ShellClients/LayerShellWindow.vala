/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

namespace Gala {
    [CCode (cname = "meta_window_get_layer_shell_info", cheader_filename = "oculus-mutter-compat.h")]
    private extern bool get_layer_shell_info (
        Meta.Window window, out uint layer, out uint anchor, out int exclusive_zone,
        out uint exclusive_edge, out uint keyboard_interactivity
    );

    private static void on_layer_shell_changed (Meta.Window window, void* user_data) {
        ((LayerShellWindow) user_data).update ();
    }
}

/**
 * A window that is a wlr-layer-shell surface. Mutter creates, sizes and positions the window from the anchors,
 * margins and size of the client; this applies what is left to the compositor: the group the window is drawn in,
 * the space it reserves for other windows (the exclusive zone) and the keyboard focus.
 */
public class Gala.LayerShellWindow : Object {
    private const uint ANCHOR_TOP = 1;
    private const uint ANCHOR_BOTTOM = 2;
    private const uint ANCHOR_LEFT = 4;
    private const uint ANCHOR_RIGHT = 8;

    private const uint LAYER_BOTTOM = 1;
    private const uint LAYER_TOP = 2;
    private const uint KEYBOARD_EXCLUSIVE = 1;

    public Meta.Window window { get; construct; }
    public WindowManagerGala wm { get; construct; }

    private uint layer = 0;
    private uint anchor = 0;
    private int exclusive_zone = 0;
    private uint exclusive_edge = 0;
    private uint keyboard_interactivity = 0;
    private bool has_group = false;
    private bool focus_wanted = false;

    public LayerShellWindow (WindowManagerGala wm, Meta.Window window) {
        Object (wm: wm, window: window);
    }

    construct {
        window.stick ();

        Signal.connect (window, "layer-shell-changed", (Callback) on_layer_shell_changed, this);
        window.size_changed.connect (update_strut);
        window.position_changed.connect (update_strut);
        window.shown.connect (on_shown);
        window.size_changed.connect (on_size_changed);

        update ();
    }

    ~LayerShellWindow () {
        SignalHandler.disconnect_by_data (window, (void*) this);
    }

    /** The window is going away: give back its space. */
    public void release () {
        PanelWindow.set_window_strut (window.display, window, null);
    }

    public void update () {
        var old_layer = layer;
        var old_keyboard_interactivity = keyboard_interactivity;

        if (!get_layer_shell_info (window, out layer, out anchor, out exclusive_zone, out exclusive_edge, out keyboard_interactivity)) {
            return;
        }

        if (!has_group || old_layer != layer) {
            has_group = true;
            update_group ();
        }

        if (keyboard_interactivity == KEYBOARD_EXCLUSIVE && old_keyboard_interactivity != KEYBOARD_EXCLUSIVE) {
            focus ();
        }

        update_strut ();
    }

    private void update_group () {
        // Below the windows: a desktop. Mutter makes these desktop windows and keeps them out of the switcher.
        if (layer < LAYER_TOP) {
            return;
        }

        // The overlay layer is not put in the overlay group on purpose, as that is drawn over the lock screen
        wm.override_window_group (window, DESKTOP_SHELL);
    }

    private void on_shown () {
        if (keyboard_interactivity == KEYBOARD_EXCLUSIVE) {
            focus ();
        }

        update_strut ();
    }

    private void on_size_changed () {
        if (focus_wanted && keyboard_interactivity == KEYBOARD_EXCLUSIVE) {
            focus ();
        }
    }

    private void focus () {
        // Mutter divides by the area of the window when it gives it the focus while a popover is open, and a
        // surface has no size before its first buffer. Focus it once it has one.
        var frame = window.get_frame_rect ();
        focus_wanted = frame.width <= 0 || frame.height <= 0;
        if (focus_wanted) {
            return;
        }

        if (window.mapped || window.showing_on_its_workspace ()) {
            window.focus (window.display.get_current_time ());
        }
    }

    /** The edge the exclusive zone applies to, or 0 if the anchors don't say. */
    private uint get_zone_edge () {
        if (exclusive_edge != 0) {
            return exclusive_edge;
        }

        // The zone is for the one edge that is anchored while the opposite edge isn't
        uint edge = 0;
        if ((anchor & ANCHOR_TOP) != 0 && (anchor & ANCHOR_BOTTOM) == 0) {
            edge |= ANCHOR_TOP;
        }

        if ((anchor & ANCHOR_BOTTOM) != 0 && (anchor & ANCHOR_TOP) == 0) {
            edge |= ANCHOR_BOTTOM;
        }

        if ((anchor & ANCHOR_LEFT) != 0 && (anchor & ANCHOR_RIGHT) == 0) {
            edge |= ANCHOR_LEFT;
        }

        if ((anchor & ANCHOR_RIGHT) != 0 && (anchor & ANCHOR_LEFT) == 0) {
            edge |= ANCHOR_RIGHT;
        }

        // Two edges (a corner) can't tell which one is meant
        return edge == ANCHOR_TOP || edge == ANCHOR_BOTTOM || edge == ANCHOR_LEFT || edge == ANCHOR_RIGHT ? edge : 0;
    }

    private void update_strut () {
        var edge = get_zone_edge ();
        if (exclusive_zone <= 0 || edge == 0 || !window.showing_on_its_workspace ()) {
            PanelWindow.set_window_strut (window.display, window, null);
            return;
        }

        var frame = window.get_frame_rect ();
        var monitor = window.display.get_monitor_geometry (Utils.get_window_monitor (window));

        // The margin counts towards the space that is reserved
        Meta.Strut strut = { };
        switch (edge) {
            case ANCHOR_TOP:
                var size = frame.y - monitor.y + exclusive_zone;
                strut.rect = { frame.x, monitor.y, frame.width, size };
                strut.side = TOP;
                break;

            case ANCHOR_BOTTOM:
                var size = monitor.y + monitor.height - (frame.y + frame.height) + exclusive_zone;
                strut.rect = { frame.x, monitor.y + monitor.height - size, frame.width, size };
                strut.side = BOTTOM;
                break;

            case ANCHOR_LEFT:
                var size = frame.x - monitor.x + exclusive_zone;
                strut.rect = { monitor.x, frame.y, size, frame.height };
                strut.side = LEFT;
                break;

            default:
                var size = monitor.x + monitor.width - (frame.x + frame.width) + exclusive_zone;
                strut.rect = { monitor.x + monitor.width - size, frame.y, size, frame.height };
                strut.side = RIGHT;
                break;
        }

        PanelWindow.set_window_strut (window.display, window, strut);
    }
}
