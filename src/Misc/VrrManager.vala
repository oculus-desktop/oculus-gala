/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/gaming): not for elementary upstream.
 * Removal condition: elementary adds a variable refresh rate policy to Gala.
 */

/**
 * Applies the "vrr-mode" policy. mutter exposes variable refresh rate as separate monitor modes
 * ("refresh-rate-mode" = "variable") next to the fixed ones, so enabling VRR means asking
 * org.gnome.Mutter.DisplayConfig for the variable twin of a monitor's current mode (same size).
 * Monitors without a variable mode are left alone.
 */
namespace Gala {
    [CCode (cname = "meta_window_get_content_type", cheader_filename = "oculus-mutter-compat.h")]
    private extern uint get_window_content_type (Meta.Window window);

    private static void on_content_type_changed (Meta.Window window, void* user_data) {
        ((VrrManager) user_data).content_type_changed ();
    }
}

public class Gala.VrrManager : Object {
    private const uint CONTENT_TYPE_PHOTO = 1;
    private const uint CONTENT_TYPE_VIDEO = 2;

    private const string BUS_NAME = "org.gnome.Mutter.DisplayConfig";
    private const string OBJECT_PATH = "/org/gnome/Mutter/DisplayConfig";
    private const uint DEBOUNCE_MS = 750; // a modeset blanks the screen: do not react to every flicker

    private enum Policy { OFF, FULLSCREEN, ALWAYS }

    public Meta.Display display { get; construct; }

    private GLib.Settings settings;
    private DBusProxy? proxy = null;
    private uint evaluate_id = 0;
    private bool applying = false;
    private Gee.HashSet<Meta.Window> watched = new Gee.HashSet<Meta.Window> ();

    public VrrManager (Meta.Display display) {
        Object (display: display);
    }

    construct {
        settings = new GLib.Settings ("io.elementary.desktop.wm.behavior");
        settings.changed["vrr-mode"].connect (queue_evaluate);
        GameMode.get_default ().notify["active"].connect (queue_evaluate);

        display.window_created.connect (watch_window);
        foreach (unowned var actor in display.get_compositor ().get_window_actors ()) {
            watch_window (actor.meta_window);
        }

        connect_proxy.begin ();
    }

    private async void connect_proxy () {
        try {
            proxy = yield new DBusProxy.for_bus (
                BusType.SESSION, DBusProxyFlags.NONE, null, BUS_NAME, OBJECT_PATH, "org.gnome.Mutter.DisplayConfig"
            );
        } catch (Error e) {
            warning ("VRR policy disabled, no DisplayConfig: %s", e.message);
            return;
        }

        proxy.g_signal.connect ((sender, signal_name) => {
            if (signal_name == "MonitorsChanged") {
                queue_evaluate ();
            }
        });
        queue_evaluate ();
    }

    private Policy get_policy () {
        switch (settings.get_string ("vrr-mode")) {
            case "always": return ALWAYS;
            case "fullscreen": return FULLSCREEN;
            default: return OFF;
        }
    }

    private void watch_window (Meta.Window window) {
        if (window.window_type != NORMAL || !watched.add (window)) {
            return;
        }

        window.notify["fullscreen"].connect (queue_evaluate);
        window.notify["monitor"].connect (queue_evaluate);
        Signal.connect (window, "content-type-changed", (Callback) on_content_type_changed, this);
        window.unmanaged.connect (() => {
            SignalHandler.disconnect_by_data (window, (void*) this);
            watched.remove (window);
            queue_evaluate ();
        });
    }

    public void content_type_changed () {
        queue_evaluate ();
    }

    private void queue_evaluate () {
        if (evaluate_id != 0) {
            Source.remove (evaluate_id);
        }

        evaluate_id = Timeout.add (DEBOUNCE_MS, () => {
            evaluate_id = 0;
            evaluate.begin ();
            return Source.REMOVE;
        });
    }

    /** Monitor indices that currently have a fullscreen window. */
    private Gee.HashSet<int> fullscreen_monitors () {
        var monitors = new Gee.HashSet<int> ();
        foreach (var window in watched) {
            if (window.is_fullscreen () && !window.minimized) {
                // A photo or a video that fills the screen gains nothing from a variable refresh rate. Without a
                // hint, or with the hint of a game, the window is treated as before.
                var content_type = get_window_content_type (window);
                if (content_type == CONTENT_TYPE_PHOTO || content_type == CONTENT_TYPE_VIDEO) {
                    continue;
                }

                monitors.add (Utils.get_window_monitor (window));
            }
        }
        return monitors;
    }

    private bool wants_vrr (Policy policy, string connector) {
        switch (policy) {
            case ALWAYS:
                return true;
            case FULLSCREEN:
                if (GameMode.get_default ().active) {
                    return true;
                }

                var index = display.get_context ().get_backend ().get_monitor_manager ().get_monitor_for_connector (connector);
                return index >= 0 && fullscreen_monitors ().contains (index);
            default:
                return false;
        }
    }

    private async void evaluate () {
        if (proxy == null || applying) {
            return;
        }

        applying = true;
        try {
            var state = yield proxy.call (
                "GetCurrentState", null, DBusCallFlags.NONE, -1, null
            );
            var allowed = proxy.get_cached_property ("ApplyMonitorsConfigAllowed");
            if (allowed != null && !allowed.get_boolean ()) {
                return;
            }

            var policy = get_policy ();
            var request = VrrPlanner.plan (state, (connector) => wants_vrr (policy, connector));
            if (request != null) {
                yield proxy.call ("ApplyMonitorsConfig", request, DBusCallFlags.NONE, -1, null);
            }
        } catch (Error e) {
            debug ("VRR policy was not applied: %s", e.message);
        } finally {
            applying = false;
        }
    }
}
