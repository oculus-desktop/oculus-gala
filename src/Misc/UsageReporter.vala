/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Oculus Desktop: tells the family service which app is in front, so that a parent can see what a supervised account
 * used (oculus-desktop/oculus-family). The service decides whose it keeps; without it nothing happens. */
public class Gala.UsageReporter : Object {
    /* The service takes silence for longer than a few of these as not knowing */
    private const uint REPEAT_SECONDS = 30;

    public Meta.Display display { get; construct; }
    public WindowTracker window_tracker { get; construct; }

    private DBusConnection? bus = null;
    private string last_id = "";
    private string last_name = "";
    private uint pending = 0;

    public UsageReporter (Meta.Display display, WindowTracker window_tracker) {
        Object (display: display, window_tracker: window_tracker);
    }

    construct {
        start.begin ();
    }

    private async void start () {
        try {
            bus = yield Bus.get (SYSTEM);
        } catch (Error e) {
            warning ("Not reporting app usage: %s", e.message);
            return;
        }

        display.notify["focus-window"].connect (queue);
        // A window can be matched to its app after it was focused
        window_tracker.windows_changed.connect (queue);
        Timeout.add_seconds (REPEAT_SECONDS, () => {
            report (true);
            return Source.CONTINUE;
        });
        report (true);
    }

    private void queue () {
        if (pending != 0) {
            return;
        }

        pending = Timeout.add (500, () => {
            pending = 0;
            report (false);
            return Source.REMOVE;
        });
    }

    private void report (bool repeat) {
        var id = "";
        var name = "";

        unowned var window = display.focus_window;
        // The dock, panel and desktop are not apps being used
        if (window != null && (window.window_type == NORMAL || window.window_type == DIALOG ||
            window.window_type == MODAL_DIALOG || window.window_type == UTILITY)) {
            var app = window_tracker.get_app_for_window (window);
            // Windows without a desktop file are told apart by their class
            id = app.app_info != null ? app.id : app.name;
            name = app.name;
        }

        if (!repeat && id == last_id && name == last_name) {
            return;
        }

        last_id = id;
        last_name = name;
        bus.call.begin (
            "com.oculusdesktop.Family1", "/com/oculusdesktop/Family1", "com.oculusdesktop.Family1", "ReportFocus",
            new Variant ("(ss)", id.replace ("/", "-"), name), null, NO_AUTO_START, -1, null,
            (obj, res) => {
                try {
                    bus.call.end (res);
                } catch (Error e) {
                    debug ("App usage: %s", e.message);
                }
            }
        );
    }
}
