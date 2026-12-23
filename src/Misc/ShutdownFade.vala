/*
 * Copyright 2026 Oculus Desktop
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * The boot splash comes up on black once this compositor is gone, so the screen fades to black first instead of being
 * cut off. Waits on logind rather than on a dialog: the panel, the login screen, the power button and the command line
 * all shut down without asking the compositor.
 */
public class Gala.ShutdownFade : Object {
    [DBus (name = "org.freedesktop.login1.Manager")]
    private interface Manager : Object {
        public signal void prepare_for_shutdown (bool active);
        public abstract UnixInputStream inhibit (string what, string who, string why, string mode) throws DBusError, IOError;
    }

    private const uint FADE_MS = 400;

    private static ShutdownFade? instance;

    private unowned Meta.Display display;
    private Clutter.Actor stage;
    private Manager? manager = null;
    // Holding this open keeps logind waiting (a delay lock, so for no longer than its own limit)
    private UnixInputStream? inhibitor = null;
    private Clutter.Actor? black = null;

    public static void init (Meta.Display display, Clutter.Actor stage) {
        instance = new ShutdownFade ();
        instance.display = display;
        instance.stage = stage;
        instance.watch.begin ();
    }

    private async void watch () {
        try {
            manager = yield Bus.get_proxy (BusType.SYSTEM, "org.freedesktop.login1", "/org/freedesktop/login1");
            manager.prepare_for_shutdown.connect (on_prepare_for_shutdown);
            inhibit ();
        } catch (Error e) {
            // Shutting down still works, without the fade
            warning ("Cannot watch for shutdown: %s", e.message);
        }
    }

    private void inhibit () {
        try {
            inhibitor = manager.inhibit ("shutdown", "Gala", "Fade the screen to black", "delay");
        } catch (Error e) {
            warning ("Cannot delay shutdown for the fade: %s", e.message);
        }
    }

    private void on_prepare_for_shutdown (bool active) {
        if (!active) {
            // It was called off
            black?.destroy ();
            black = null;
            inhibit ();
            return;
        }

        if (black != null) {
            return;
        }

        black = new Clutter.Actor () {
            background_color = Cogl.Color.from_string ("#000000"),
            width = stage.width,
            height = stage.height,
            opacity = 0,
            reactive = true
        };
        stage.add_child (black);
        stage.set_child_above_sibling (black, null);

        var duration = Meta.Prefs.get_gnome_animations () ? FADE_MS : 0;
        black.save_easing_state ();
        black.set_easing_duration (duration);
        black.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUAD);
        black.opacity = 255;
        black.restore_easing_state ();

        // The black frame has to be on the screen before shutting down goes on
        Timeout.add (duration + 50, () => {
            inhibitor = null;
            return Source.REMOVE;
        });
    }
}
