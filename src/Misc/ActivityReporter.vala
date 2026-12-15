/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Oculus Desktop: records that an app was opened, when its first window appears, in the account's activity log
 * (oculus-activity). The Applications menu ranks by it and System Settings shows it. Done here so that every app
 * counts however it was started, and none needs to report itself. Without the service nothing happens. */
public class Gala.ActivityReporter : Object {
    public WindowTracker window_tracker { get; construct; }

    private DBusConnection? bus = null;
    private GenericSet<string> open = new GenericSet<string> (str_hash, str_equal);
    private uint pending = 0;

    public ActivityReporter (WindowTracker window_tracker) {
        Object (window_tracker: window_tracker);
    }

    construct {
        start.begin ();
    }

    private async void start () {
        try {
            bus = yield Bus.get (SESSION);
        } catch (Error e) {
            warning ("Not recording app launches: %s", e.message);
            return;
        }

        // Apps already open are not being opened now
        update (false);
        window_tracker.windows_changed.connect (queue);
    }

    private void queue () {
        if (pending != 0) {
            return;
        }

        // A window can be matched to its app a moment after it appears
        pending = Timeout.add (500, () => {
            pending = 0;
            update (true);
            return Source.REMOVE;
        });
    }

    private void update (bool record) {
        var now = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var app in AppSystem.get_default ().get_running_apps ()) {
            // Windows without a desktop file, and parts of the desktop that no menu shows, are not apps opened
            unowned var info = app.app_info;
            if (info == null || !info.should_show ()) {
                continue;
            }

            now.add (app.id);
            if (record && !(app.id in open)) {
                report (app.id, app.name);
            }
        }

        open = now;
    }

    private void report (string desktop_id, string name) {
        var id = desktop_id.has_suffix (".desktop") ? desktop_id[0:-8] : desktop_id;

        var values = new VariantDict ();
        values.insert_value ("verb", new Variant.string ("opened"));
        values.insert_value ("kind", new Variant.string ("application"));
        values.insert_value ("url", new Variant.string ("application://" + desktop_id));
        values.insert_value ("title", new Variant.string (name));
        values.insert_value ("app", new Variant.string (id));

        bus.call.begin (
            "com.oculusdesktop.Activity1", "/com/oculusdesktop/Activity1", "com.oculusdesktop.Activity1", "Record",
            new Variant.tuple ({ values.end () }), null, NONE, -1, null,
            (obj, res) => {
                try {
                    bus.call.end (res);
                } catch (Error e) {
                    debug ("App launch: %s", e.message);
                }
            }
        );
    }
}
