/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/** Which edge of the screen a panel is on. */
public enum Gala.PanelAnchor {
    TOP,
    BOTTOM,
    LEFT,
    RIGHT,
}

/** When a panel hides. The values are the ones of oculus_surface_extras_v1.hide_mode. */
public enum Gala.PanelHideMode {
    NEVER,
    MAXIMIZED_FOCUS_WINDOW,
    OVERLAPPING_FOCUS_WINDOW,
    OVERLAPPING_WINDOW,
    ALWAYS
}
