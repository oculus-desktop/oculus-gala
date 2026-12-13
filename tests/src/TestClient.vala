/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling).
 */

/**
 * A minimal Wayland client for the window-level tests: opens one window and stays until it is killed.
 * Usage: test-client WIDTH HEIGHT [MIN_WIDTH MIN_HEIGHT [adopt-and-close]]
 * With "adopt-and-close" it then opens a second window, makes it a child of the first and closes it again.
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
    if (args.length >= 6 && args[5] == "adopt-and-close") {
        var second = new Gtk.Window () { title = "gala-test-child", default_width = 200, default_height = 100 };
        // Pauses long enough for the compositor to have tracked each state
        Timeout.add (1000, () => {
            // Gives the second window a WM_CLASS of its own
            Environment.set_prgname ("gala-test-child");
            second.present ();
            return Source.REMOVE;
        });
        Timeout.add (2000, () => {
            second.set_transient_for (window);
            return Source.REMOVE;
        });
        Timeout.add (3000, () => {
            second.destroy ();
            return Source.REMOVE;
        });
    }

    new MainLoop ().run ();
    return 0;
}
