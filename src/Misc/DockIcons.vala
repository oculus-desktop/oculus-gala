/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Where a window's icon is in the Dock, relative to the Dock's surface. */
public struct Gala.IconGeometry {
    public uint64 uid;
    public int x;
    public int y;
    public int width;
    public int height;
}

/**
 * The Dock tells the shell where the icon of each window is, so that windows are minimized into it and come back
 * out of it. The positions are kept relative to the Dock, which may hide or move to another display.
 */
public class Gala.DockIcons : Object {
    private static DockIcons? instance;

    public static unowned DockIcons get_default () {
        if (instance == null) {
            instance = new DockIcons ();
        }

        return instance;
    }

    private HashTable<uint64?, Mtk.Rectangle?> rects = new HashTable<uint64?, Mtk.Rectangle?> (int64_hash, int64_equal);

    /** Replaces all that was known before. */
    public void set_geometries (IconGeometry[] geometries) {
        rects.remove_all ();

        foreach (unowned var geometry in geometries) {
            if (geometry.width > 0 && geometry.height > 0) {
                Mtk.Rectangle rect = { geometry.x, geometry.y, geometry.width, geometry.height };
                rects[geometry.uid] = rect;
            }
        }
    }

    /**
     * The icon to minimize a window into, on the stage: the one in the Dock, or else the one an X11 client gave.
     *
     * @param dock_frame where the Dock is, or null if there is none
     */
    public bool get_target (uint64 uid, Mtk.Rectangle? dock_frame, Meta.Window? window, out Mtk.Rectangle target) {
        var rect = rects[uid];
        if (dock_frame != null && rect != null) {
            target = { dock_frame.x + rect.x, dock_frame.y + rect.y, rect.width, rect.height };
            return true;
        }

        target = {};
        return window != null && window.get_icon_geometry (out target) && target.width > 0 && target.height > 0;
    }

    /**
     * The pivot point and scale with which an actor exactly covers the icon.
     */
    public static void transform_to_icon (
        Mtk.Rectangle icon, float x, float y, float width, float height,
        out float pivot_x, out float pivot_y, out double scale_x, out double scale_y
    ) {
        scale_x = width > 0 ? icon.width / (double) width : 0.0;
        scale_y = height > 0 ? icon.height / (double) height : 0.0;
        // The point that stays where it is while scaling. There is none along an axis where the sizes are equal.
        pivot_x = width > 0 && width != icon.width ? (icon.x - x) / (width - icon.width) : 0.5f;
        pivot_y = height > 0 && height != icon.height ? (icon.y - y) / (height - icon.height) : 0.5f;
    }
}
