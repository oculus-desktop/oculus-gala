/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/** A layer surface covering the desktop of one monitor. See oculus-desktop-shell-v1. */
public class Gala.DesktopWindow : PositionedWindow {
    /** The output the client chose. */
    public int monitor_index { get { return Utils.get_window_monitor (window); } }

    public DesktopWindow (Meta.Window window) {
        Object (window: window);
    }

    protected override void position_window () {
        // Mutter sizes and places layer surfaces from their anchors
    }

    protected override void get_window_position (Mtk.Rectangle window_rect, out int x, out int y) {
        x = window_rect.x;
        y = window_rect.y;
    }
}
