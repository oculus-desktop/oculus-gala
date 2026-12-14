/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/**
 * A copy of what is drawn on a monitor's desktop, laid over a clone of the wallpaper: it belongs to the wallpaper,
 * so it shows wherever the multitasking view draws that.
 */
public class Gala.DesktopClone : Clutter.Actor {
    public int monitor_index { get; construct; }

    private Clutter.Clone? clone = null;

    public DesktopClone (int monitor_index) {
        Object (monitor_index: monitor_index);
    }

    construct {
        ShellClientsManager.get_instance ().desktop_windows_changed.connect (update);
        update ();
    }

    private void update () {
        clone?.destroy ();
        clone = null;

        var window = ShellClientsManager.get_instance ().get_desktop_window (monitor_index);
        if (window == null) {
            return;
        }

        clone = new Clutter.Clone ((Meta.WindowActor) window.get_compositor_private ());
        add_child (clone);
    }
}
