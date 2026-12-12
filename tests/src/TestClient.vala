/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

/**
 * A minimal Wayland client for the window-level tests: opens one window and stays until it is killed.
 * Usage: test-client WIDTH HEIGHT [MIN_WIDTH MIN_HEIGHT]
 */
int main (string[] args) {
    if (args.length < 3) {
        stderr.printf ("usage: %s WIDTH HEIGHT [MIN_WIDTH MIN_HEIGHT]\n", args[0]);
        return 2;
    }

    Gtk.init ();

    var window = new Gtk.Window () {
        title = "gala-test-client",
        default_width = int.parse (args[1]),
        default_height = int.parse (args[2])
    };

    if (args.length >= 5) {
        window.set_size_request (int.parse (args[3]), int.parse (args[4]));
    }

    window.present ();
    new MainLoop ().run ();
    return 0;
}
