/*
 * Copyright 2012 Tom Beckmann
 * Copyright 2012 Rico Tzschichholz
 * Copyright 2023 elementary, Inc. <https://elementary.io>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Creates a new ClutterTexture with an icon for the window at the given size.
 * This is recommended way to grab an icon for a window as this method will make
 * sure the icon is updated if it becomes available at a later point.
 */
namespace Gala {
    [CCode (cname = "meta_window_get_toplevel_icon_name", cheader_filename = "oculus-toplevel-icon-compat.h")]
    private extern unowned string? get_toplevel_icon_name (Meta.Window window);

    [CCode (cname = "meta_window_get_toplevel_icon_png", cheader_filename = "oculus-toplevel-icon-compat.h")]
    private extern unowned Bytes? get_toplevel_icon_png (Meta.Window window);

    private static void on_toplevel_icon_changed (Meta.Window window, void* user_data) {
        ((WindowIcon) user_data).reload_icon ();
    }
}

public class Gala.WindowIcon : Clutter.Actor {
    public Meta.Window window { get; construct; }
    public int icon_size { get; construct; }
    public int scale { get; construct; }

    private Icon icon;
    private Icon? badge = null;

    /**
     * Creates a new WindowIcon
     *
     * @param window               The window for which to create the icon
     * @param icon_size            The size of the icon in pixels
     * @param scale                The desired scale of the icon
     */
    public WindowIcon (Meta.Window window, int icon_size, int scale = 1) {
        Object (window: window,
            icon_size: icon_size,
            scale: scale);
    }

    construct {
        icon = new Icon (icon_size, scale);
        add_child (icon);

        /**
         * Sometimes a WindowIcon is constructed on Meta.Display::window_created.
         * In this case it can happen that we don't have any info about the app yet so we can't get the
         * correct icon. Therefore we check whether the info becomes available at some point
         * and if it does we try to get a new icon.
         */
        window.notify["wm-class"].connect (reload_icon);
        window.notify["gtk-application-id"].connect (reload_icon);
        Signal.connect (window, "toplevel-icon-changed", (Callback) on_toplevel_icon_changed, this);

        reload_icon ();
    }

    ~WindowIcon () {
        SignalHandler.disconnect_by_data (window, (void*) this);
    }

    /**
     * A window that has its own icon (xdg-toplevel-icon) shows it, with the icon of the app in the corner.
     * Otherwise it shows the icon of the app.
     */
    public void reload_icon () {
        var app_icon = Utils.get_icon_for_window (window);

        var name = get_toplevel_icon_name (window);
        unowned var png = get_toplevel_icon_png (window);

        // Windows programs under Wine only tell a 32x32 icon; their .exe has the real ones
        Bytes? wine_png = null;
        if (name == null && png == null) {
            wine_png = WineIcon.get_png (window);
        }

        if (name != null && Icon.has_themed_icon (name)) {
            icon.gicon = new ThemedIcon (name);
        } else if (png != null) {
            icon.png = png;
        } else if (wine_png != null) {
            icon.png = wine_png;
        } else {
            icon.gicon = app_icon;
            remove_badge ();
            return;
        }

        if (badge == null) {
            badge = new Icon (icon_size / 2, scale);
            add_child (badge);
            badge.set_position (icon.width - badge.width, icon.height - badge.height);
        }

        badge.gicon = app_icon;
    }

    private void remove_badge () {
        if (badge != null) {
            remove_child (badge);
            badge = null;
        }
    }
}
