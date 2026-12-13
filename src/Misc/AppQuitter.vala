/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/**
 * Quits an app on the user's request: asks its windows to close and, if some are still open
 * after {@link TIMEOUT_SECONDS}, offers to force the app to quit.
 */
public class Gala.AppQuitter : GLib.Object {
    // What Windows waits for an app to close before offering to end it
    private const int TIMEOUT_SECONDS = 20;
    private const int POLL_MILLISECONDS = 500;

    private static GLib.HashTable<string, AppQuitter>? pending = null;

    public unowned Meta.Display display { private get; construct; }
    public string app_id { private get; construct; }

    private int64 deadline;
    private uint poll_id = 0;
    private AccessDialog? dialog = null;
    private bool finished = false;

    private AppQuitter (Meta.Display display, string app_id) {
        Object (display: display, app_id: app_id);
    }

    /**
     * Whether the user is quitting this app right now. Our dialog then stands in for the
     * "not responding" one.
     */
    public static bool is_quitting (string app_id) {
        return pending != null && pending.contains (app_id);
    }

    public static void quit (Meta.Display display, string app_id) throws IOError {
        unowned var app = AppSystem.get_default ().lookup_app (app_id);
        if (app == null) {
            throw new IOError.NOT_FOUND ("App not found");
        }

        if (pending == null) {
            pending = new GLib.HashTable<string, AppQuitter> (str_hash, str_equal);
        }

        var quitter = pending[app_id];
        if (quitter == null) {
            quitter = new AppQuitter (display, app_id);
            pending[app_id] = quitter;
            quitter.start ();
        }

        foreach (var window in quitter.get_windows ()) {
            if (window.can_close ()) {
                window.@delete (display.get_current_time ());
            }
        }
    }

    private GLib.List<unowned Meta.Window> get_windows () {
        var windows = new GLib.List<unowned Meta.Window> ();

        unowned var app = AppSystem.get_default ().lookup_app (app_id);
        if (app == null) {
            return windows;
        }

        foreach (unowned var window in app.get_windows ()) {
            if (!window.is_override_redirect () && !window.is_skip_taskbar ()) {
                windows.append (window);
            }
        }

        return windows;
    }

    private void start () {
        deadline = get_monotonic_time () + TIMEOUT_SECONDS * TimeSpan.SECOND;

        poll_id = Timeout.add (POLL_MILLISECONDS, () => {
            if (get_windows ().length () == 0) {
                poll_id = 0;
                quit_background_process.begin ();
                finish ();
                return Source.REMOVE;
            }

            if (dialog == null && get_monotonic_time () >= deadline) {
                offer_force_quit ();
            }

            // offer_force_quit () may have finished already
            return poll_id != 0 ? Source.CONTINUE : Source.REMOVE;
        });
    }

    private void offer_force_quit () {
        unowned var app = AppSystem.get_default ().lookup_app (app_id);

        dialog = new AccessDialog (
            _("“%s” has not quit").printf (app.name),
            _("It may be busy, or waiting for you to answer a question. Forcing it to quit loses unsaved changes."),
            "computer-fail"
        ) {
            accept_label = _("Force Quit"),
            deny_label = _("Wait"),
            destructive = true,
            parent = get_windows ().data
        };
        dialog.response.connect ((response) => {
            // Closing the dialog ourselves also answers it
            if (finished) {
                return;
            }

            if (response == 0) {
                force_quit ();
            }

            // Answered, so there is nothing left to close
            dialog = null;
            finish ();
        });
        dialog.show ();

        if (dialog != null && !dialog.is_shown) {
            warning ("Unable to offer to force quit %s: no dialog portal", app_id);
            finish ();
        }
    }

    private void force_quit () {
        var own_pid = Posix.getpid ();

        foreach (var window in get_windows ()) {
            var pid = window.get_pid ();
            // Never take the compositor itself down
            if (pid == own_pid) {
                continue;
            }

            if (pid > 1) {
                // Look this up while the process is still there
                var instance = get_flatpak_instance ((int) pid);
                if (instance != null) {
                    try {
                        new Subprocess (NONE, "flatpak", "kill", instance);
                    } catch (Error e) {
                        warning ("Failed to kill Flatpak instance of %s: %s", app_id, e.message);
                    }
                }

                // A hung process never reads the error Window.kill () sends a Wayland client
                Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
            }

            window.kill ();
        }
    }

    private static string? get_flatpak_instance (int pid) {
        try {
            var info = new KeyFile ();
            info.load_from_file ("/proc/%d/root/.flatpak-info".printf (pid), NONE);
            return info.get_string ("Instance", "instance-id");
        } catch (Error e) {
            return null;
        }
    }

    // Apps that stay running without windows (e.g. in the background or a tray) are asked
    // to quit too. Nothing is left to save at this point.
    private async void quit_background_process () {
        var bus_name = app_id.has_suffix (".desktop") ? app_id[0:app_id.length - ".desktop".length] : app_id;
        if (!GLib.DBus.is_name (bus_name)) {
            return;
        }

        var object_path = "/" + bus_name.replace (".", "/").replace ("-", "_");
        if (!Variant.is_object_path (object_path)) {
            return;
        }

        try {
            var session_bus = yield Bus.get (SESSION);
            yield session_bus.call (
                bus_name, object_path, "org.freedesktop.Application", "ActivateAction",
                new Variant ("(s@av@a{sv})", "quit",
                    new Variant.array (VariantType.VARIANT, {}),
                    new Variant.array (new VariantType.dict_entry (VariantType.STRING, VariantType.VARIANT), {})
                ),
                null, NO_AUTO_START, -1
            );
        } catch (Error e) {
            // Most apps have exited by now or don't offer the action
            debug ("Could not quit %s over D-Bus: %s", app_id, e.message);
        }
    }

    private void finish () {
        finished = true;

        if (poll_id != 0) {
            Source.remove (poll_id);
            poll_id = 0;
        }

        if (dialog != null && dialog.is_shown) {
            dialog.close ();
        }

        // The dialog's handler refers back to us
        dialog = null;
        pending.remove (app_id);
    }
}
