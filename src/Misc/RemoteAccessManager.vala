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

    [DBus (visible = false)]
    public RemoteAccessManager (Meta.Display display) {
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
