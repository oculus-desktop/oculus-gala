/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling): not for elementary upstream.
 */

/**
 * What the shell, Quick Settings and Settings see of auto-tiling: whether the current workspace is tiled, and a way
 * to switch it. "Enabled" always means the workspace that is showing now, and it changes when that workspace
 * changes as well as when tiling is toggled.
 */
[DBus (name = "com.oculusdesktop.gala.Tiling")]
public class Gala.Tiling.TilingDBus : Object {
    [DBus (visible = false)]
    public TilingManager manager { get; construct; }

    public bool enabled {
        get { return manager.is_enabled (active_workspace ()); }
    }

    /**
     * Emitted whenever {@link enabled} changes. Clients follow this signal rather than property notifications,
     * which Vala's DBus server does not send on its own.
     */
    public signal void changed (bool enabled);

    public TilingDBus (TilingManager manager) {
        Object (manager: manager);
    }

    construct {
        manager.enabled_changed.connect ((workspace) => {
            if (workspace == active_workspace ()) {
                announce ();
            }
        });

        manager.display.get_workspace_manager ().active_workspace_changed.connect (announce);
    }

    private void announce () {
        notify_property ("enabled");
        changed (enabled);
    }

    public void toggle () throws DBusError, IOError {
        manager.toggle (active_workspace ());
    }

    public void set_enabled (bool value) throws DBusError, IOError {
        manager.set_enabled (active_workspace (), value);
    }

    private Meta.Workspace active_workspace () {
        return manager.display.get_workspace_manager ().get_active_workspace ();
    }
}
