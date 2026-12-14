/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/** A window covering the desktop of one monitor. See oculus-desktop-shell-v1. */
public class Gala.DesktopWindow : PositionedWindow {
    /** Connector of the monitor, or empty to follow the primary monitor. */
    public string connector { get; construct; }

    public int monitor_index {
        get {
            if (connector == "") {
                return window.display.get_primary_monitor ();
            }

            unowned var monitor_manager = window.display.get_context ().get_backend ().get_monitor_manager ();
            return monitor_manager.get_monitor_for_connector (connector);
        }
    }

    public DesktopWindow (Meta.Window window, string connector) {
        Object (window: window, connector: connector);
    }

    construct {
        position_window ();
    }

    protected override void position_window () {
        var index = monitor_index;
        if (index < 0 || index >= window.display.get_n_monitors ()) {
            // The monitor was unplugged; the client is expected to close this window
            return;
        }

        var monitor = window.display.get_monitor_geometry (index);
        var frame = window.get_frame_rect ();
        if (frame.x != monitor.x || frame.y != monitor.y || frame.width != monitor.width || frame.height != monitor.height) {
            window.move_resize_frame (false, monitor.x, monitor.y, monitor.width, monitor.height);
        }
    }

    protected override void get_window_position (Mtk.Rectangle window_rect, out int x, out int y) {
        x = window_rect.x;
        y = window_rect.y;
    }
}
