/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/**
 * Oculus Desktop: tells the panel when something is controlling or recording the screen, and
 * stops it on request. Covers every Mutter remote desktop and screen cast session, including
 * programs that call Mutter directly. Downstream only; remove if upstream Gala gains an indicator.
 */
[DBus (name="com.oculusdesktop.gala.RemoteAccess")]
public class Gala.RemoteAccessManager : Object {
    public signal void active_changed (bool active);

    private GenericArray<Meta.RemoteAccessHandle> handles = new GenericArray<Meta.RemoteAccessHandle> ();

    private WindowManagerGala wm;
    // The RDP server's bus name while it has a client connected
    private string? remote_desktop_server = null;
    private uint remote_desktop_watch = 0;

    [DBus (visible = false)]
    public RemoteAccessManager (WindowManagerGala wm) {
        this.wm = wm;
        // A marker left behind by a compositor that crashed with a client connected
        set_remote_client_marker (false);
        unowned var display = wm.get_display ();
        unowned var monitor_manager = display.get_context ().get_backend ().get_monitor_manager ();
        monitor_manager.monitors_changed.connect (() => {
            if (remote_desktop_server != null) {
                show_only_virtual_monitors.begin ();
            }
        });

        unowned var controller = display.get_context ().get_backend ().get_remote_access_controller ();
        if (controller != null) {
            controller.new_handle.connect (on_new_handle);
        }
    }

    public bool get_active () throws DBusError, IOError {
        return handles.length > 0;
    }

    public void stop_all () throws DBusError, IOError {
        // Stopping a handle can remove it from the list right away
        Meta.RemoteAccessHandle[] current = {};
        for (uint i = 0; i < handles.length; i++) {
            current += handles[i];
        }

        foreach (unowned var handle in current) {
            handle.stop ();
        }
    }

    /**
     * Called by the RDP server when a client connects and disconnects. While one is connected the physical
     * screens show nothing, and the session is locked on the way in and on the way out. Also undone if the
     * server goes away.
     */
    public void set_remote_desktop_client (bool connected, BusName sender) throws DBusError, IOError {
        if (connected) {
            if (remote_desktop_server != null && remote_desktop_server != sender) {
                throw new DBusError.FAILED ("Another remote desktop client is connected");
            }
            if (remote_desktop_server != null) {
                return;
            }
            // Refusing makes the server drop the client, which is better than showing it an unlocked desktop
            if (wm.screensaver == null) {
                throw new DBusError.FAILED ("The screen cannot be locked");
            }

            remote_desktop_server = sender;
            remote_desktop_watch = Bus.watch_name (SESSION, sender, NONE, null, () => remote_desktop_left ());
            // Before the lock, so no prompt can start without it
            set_remote_client_marker (true);

            // Lock before touching the monitors, so a physical screen that keeps its last frame keeps the lock screen
            lock_session ();
            show_only_virtual_monitors.begin ();
        } else if (remote_desktop_server == sender) {
            remote_desktop_left ();
        }
    }

    public bool get_remote_desktop_client () throws DBusError, IOError {
        return remote_desktop_server != null;
    }

    // For the RDP server, which keeps the clipboard from its client until the session is unlocked
    public bool get_locked () throws DBusError, IOError {
        return wm.screensaver == null || wm.screensaver.session_locker.is_locked;
    }

    /**
     * PolicyKit prompts accept a PIN, but never while someone is typing from a remote desktop client. The PAM module
     * (pam_oculus_pin.so local-only), which runs as root and cannot ask this session, looks for this file.
     */
    private static void set_remote_client_marker (bool present) {
        var path = Path.build_filename (Environment.get_user_runtime_dir (), "oculus-remote-client");
        try {
            if (present) {
                FileUtils.set_contents (path, "");
            } else {
                File.new_for_path (path).delete ();
            }
        } catch (Error e) {
            if (!(e is IOError.NOT_FOUND)) {
                warning ("Could not update %s: %s", path, e.message);
            }
        }
    }

    private void remote_desktop_left () {
        remote_desktop_server = null;
        Bus.unwatch_name (remote_desktop_watch);
        set_remote_client_marker (false);
        // Mutter brings the usual layout back by itself once the virtual monitor is gone
        lock_session ();
    }

    private void lock_session () {
        if (wm.screensaver == null) {
            return;
        }

        unowned var locker = wm.screensaver.session_locker;
        // A prompt that is already showing chose between the sign-in rules with and without PIN when it started
        if (locker.in_greeter) {
            ShellClientsManager.get_instance ().stop_lock_client ();
            ShellClientsManager.get_instance ().start_lock_client ();
            return;
        }

        locker.@lock (false);
        // Show the password prompt at once rather than a black screen until a key is pressed
        locker.wake ();
    }

    // A temporary layout: nothing is saved, and it falls away when the virtual monitor does
    private async void show_only_virtual_monitors () {
        try {
            var bus = yield Bus.get (SESSION);
            var state = yield bus.call (
                "org.gnome.Mutter.DisplayConfig", "/org/gnome/Mutter/DisplayConfig", "org.gnome.Mutter.DisplayConfig",
                "GetCurrentState", null, null, NONE, -1
            );

            var logical = new VariantBuilder (new VariantType ("a(iiduba(ssa{sv}))"));
            var x = 0;
            var found = false;
            var has_physical = false;
            foreach (var monitor in state.get_child_value (1)) {
                var connector = monitor.get_child_value (0).get_child_value (0).get_string ();
                // Mutter names virtual monitors Meta-N
                if (!connector.has_prefix ("Meta-")) {
                    continue;
                }

                string? mode_id = null;
                var width = 0;
                foreach (var mode in monitor.get_child_value (1)) {
                    var current = mode.get_child_value (6).lookup_value ("is-current", VariantType.BOOLEAN);
                    if (mode_id == null || (current != null && current.get_boolean ())) {
                        mode_id = mode.get_child_value (0).get_string ();
                        width = mode.get_child_value (1).get_int32 ();
                    }
                }
                if (mode_id == null) {
                    continue;
                }

                var monitors = new VariantBuilder (new VariantType ("a(ssa{sv})"));
                monitors.add ("(ss@a{sv})", connector, mode_id, new Variant.array (new VariantType ("{sv}"), {}));
                logical.add ("(iidub@a(ssa{sv}))", x, 0, 1.0, 0u, !found, monitors.end ());
                found = true;
                x += width;
            }

            foreach (var logical_monitor in state.get_child_value (2)) {
                foreach (var spec in logical_monitor.get_child_value (5)) {
                    has_physical = has_physical || !spec.get_child_value (0).get_string ().has_prefix ("Meta-");
                }
            }

            // Without a virtual monitor the client is mirroring a physical one, which has to stay on
            if (!found || !has_physical) {
                return;
            }

            yield bus.call (
                "org.gnome.Mutter.DisplayConfig", "/org/gnome/Mutter/DisplayConfig", "org.gnome.Mutter.DisplayConfig",
                "ApplyMonitorsConfig", new Variant (
                    "(uu@a(iiduba(ssa{sv}))@a{sv})", state.get_child_value (0).get_uint32 (), 1u, logical.end (),
                    new Variant.array (new VariantType ("{sv}"), {})
                ), null, NONE, -1
            );
        } catch (Error e) {
            warning ("Unable to turn off the physical monitors: %s", e.message);
        }
    }

    private void on_new_handle (Meta.RemoteAccessHandle handle) {
        handles.add (handle);
        handle.stopped.connect (on_handle_stopped);

        if (handles.length == 1) {
            active_changed (true);
        }
    }

    private void on_handle_stopped (Meta.RemoteAccessHandle handle) {
        handle.stopped.disconnect (on_handle_stopped);

        if (handles.remove (handle) && handles.length == 0) {
            active_changed (false);
        }
    }
}
