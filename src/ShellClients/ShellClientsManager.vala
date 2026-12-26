/*
 * Copyright 2024 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class Gala.ShellClientsManager : Object, GestureTarget {
    private static ShellClientsManager instance;

    public static void init (WindowManagerGala wm, InputMethod im) {
        if (instance != null) {
            return;
        }

        instance = new ShellClientsManager (wm, im);
    }

    public static unowned ShellClientsManager? get_instance () {
        return instance;
    }

    /** Emitted when a window was put on or removed from a desktop. */
    public signal void desktop_windows_changed ();

    /** Whether the applications menu keys show the desktop instead. Set by the desktop client. */
    public bool launcher_key_shows_desktop { get; set; default = false; }

    public WindowManagerGala wm { get; construct; }
    public InputMethod im { get; construct; }

    private NotificationsClient notifications_client;
    private ManagedClient[] protocol_clients = {};

    private int starting_panels = 0;

    private GLib.HashTable<Meta.Window, PanelWindow> panel_windows = new GLib.HashTable<Meta.Window, PanelWindow> (null, null);
    private GLib.HashTable<Meta.Window, ExtendedBehaviorWindow> positioned_windows = new GLib.HashTable<Meta.Window, ExtendedBehaviorWindow> (null, null);
    private GLib.HashTable<Meta.Window, MonitorLabelWindow> monitor_label_windows = new GLib.HashTable<Meta.Window, MonitorLabelWindow> (null, null);
    private GLib.HashTable<Meta.Window, DesktopWindow> desktop_windows = new GLib.HashTable<Meta.Window, DesktopWindow> (null, null);
    private LayerShellApproval layer_shell_approval = new LayerShellApproval ();
    private GLib.HashTable<Meta.Window, PanelAttachment> panel_attachments = new GLib.HashTable<Meta.Window, PanelAttachment> (null, null);
    private GLib.HashTable<Meta.Window, LayerShellWindow> layer_shell_windows = new GLib.HashTable<Meta.Window, LayerShellWindow> (null, null);
    private IBusCandidateWindow? ibus_candidate_window = null;
    private ManagedClient? lock_client = null;
    private OSKWindow? osk_window = null;

    private ShellClientsManager (WindowManagerGala wm, InputMethod im) {
        Object (wm: wm, im: im);
    }

    construct {
        notifications_client = new NotificationsClient (wm.get_display ());

        wm.get_display ().window_created.connect (on_window_created);

        start_clients.begin ();

        Timeout.add_seconds_once (5, on_failsafe_timeout);
    }

    /** Windows of wlr-layer-shell clients are made by mutter; this finds them. */
    private void on_window_created (Meta.Window window) {
        uint layer, anchor, exclusive_edge, keyboard_interactivity;
        int exclusive_zone;
        if (!get_layer_shell_info (window, out layer, out anchor, out exclusive_zone, out exclusive_edge, out keyboard_interactivity)) {
            return;
        }

        layer_shell_approval.watch (window);

        var layer_window = new LayerShellWindow (wm, window);
        layer_shell_windows[window] = layer_window;

        // connect_after so the strut is given back after everything else is done with the window
        window.unmanaging.connect_after ((_window) => {
            layer_window.release ();
            layer_shell_windows.remove (_window);
        });
    }

    private async void start_clients () {
        // Prioritize user config over system
        (unowned string)[] config_dirs = { Environment.get_user_config_dir () };
        foreach (unowned var dir in Environment.get_system_config_dirs ()) {
            config_dirs += dir;
        }

        string? path = null;
        foreach (unowned var dir in config_dirs) {
            var file_path = Path.build_filename (dir, "io.elementary.desktop.wm.shell");
            if (FileUtils.test (file_path, EXISTS)) {
                path = file_path;
                break;
            }
        }

        if (path == null) {
            warning ("No shell config file found.");
            return;
        }

        var file = File.new_for_path (path);

        Bytes bytes;
        try {
            bytes = yield file.load_bytes_async (null, null);
        } catch (Error e) {
            warning ("Failed to load shell config file: %s", e.message);
            return;
        }

        var key_file = new KeyFile ();
        try {
            key_file.load_from_bytes (bytes, NONE);
        } catch (Error e) {
            warning ("Failed to parse shell config file: %s", e.message);
            return;
        }

        foreach (var group in key_file.get_groups ()) {
            try {
                var type = key_file.get_string (group, "session-type");
                if (type != SessionSettings.get_shell_clients_type ()) {
                    continue;
                }
            } catch (Error e) {
                warning ("Failed to check session type for client %s, assuming it should be launched: %s", group, e.message);
            }

            try {
                starting_panels += key_file.get_integer (group, "wait-for-n-panels");
            } catch (Error e) {
                warning ("Failed to check how many panels should be awaited, assuming 0: %s", e.message);
            }

            try {
                var args = key_file.get_string_list (group, "args");
                protocol_clients += new ManagedClient (wm.get_display (), args);
            } catch (Error e) {
                warning ("Failed to load launch args for client %s: %s", group, e.message);
            }
        }
    }

    private void on_failsafe_timeout () {
        if (starting_panels > 0) {
            warning ("%d panels failed to start in time, showing the others", starting_panels);

            starting_panels = 0;
            foreach (var window in panel_windows.get_values ()) {
                start_panel (window);
            }

            Afterimage.get_default ()?.panels_started ();
        }
    }

    public void set_anchor (Meta.Window window, PanelAnchor anchor, bool layer_shell = false) {
        if (window in panel_windows) {
            panel_windows[window].anchor = anchor;
            return;
        }

        window.set_type (DOCK);

        panel_windows[window] = new PanelWindow (wm, window, anchor, layer_shell);

        if (SessionSettings.is_greeter ()) {
            wm.override_window_group (window, LOCK_SCREEN_SHELL);
        } else {
            wm.override_window_group (window, DESKTOP_SHELL);
        }

        InternalUtils.wait_for_window_actor_visible (window, on_panel_ready);

        // connect_after so we make sure the PanelWindow can destroy its barriers and struts
        window.unmanaging.connect_after ((_window) => {
            panel_windows.remove (_window);
            update_panel_attachments ();
        });
    }

    private void on_panel_ready (Meta.WindowActor actor) {
        // The afterimage shows the top panel only, so it need not wait for the dock, which is the slow one to map
        unowned var afterimage = Afterimage.get_default ();
        var panel = panel_windows[actor.meta_window];
        update_panel_attachments ();
        if (starting_panels > 0 && panel != null && panel.anchor == PanelAnchor.TOP &&
            afterimage != null && afterimage.covers_screen ()) {
            panel.animate_start ();
            afterimage.panels_started ();
        }

        if (starting_panels == 0) {
            start_panel (panel_windows[actor.meta_window]);
            Afterimage.get_default ()?.panels_started ();
            return;
        }

        starting_panels--;
        assert (starting_panels >= 0);

        if (starting_panels == 0) {
            foreach (var window in panel_windows.get_values ()) {
                start_panel (window);
            }

            Afterimage.get_default ()?.panels_started ();
        }
    }

    /**
     * Straight after a greeter the top panel is already on screen in the afterimage and slides in behind it. The dock
     * waits for the afterimage to go, so it is seen to appear.
     */
    private void start_panel (PanelWindow panel) {
        unowned var afterimage = Afterimage.get_default ();
        if (afterimage != null && afterimage.covers_screen () && panel.anchor != PanelAnchor.TOP) {
            afterimage.start_after_frame (panel);
            return;
        }

        panel.animate_start ();
    }

    /**
     * A layer surface that asks for panel behavior (hiding, showing in the multitasking view) is handled by a
     * PanelWindow. Mutter keeps positioning it from its anchors.
     */
    private bool ensure_layer_panel (Meta.Window window) {
        if (window in panel_windows) {
            return true;
        }

        uint layer, anchor, exclusive_edge, keyboard_interactivity;
        int exclusive_zone;
        if (!get_layer_shell_info (window, out layer, out anchor, out exclusive_zone, out exclusive_edge, out keyboard_interactivity)) {
            warning ("Panel behavior was requested for a surface that is not a layer surface.");
            return false;
        }

        // Top and bottom of the screen, as in the Pantheon panels. Below the windows there is nothing to hide from.
        if (layer < 2) {
            warning ("Panel behavior was requested for a layer surface below the windows.");
            return false;
        }

        PanelAnchor side = BOTTOM;
        if ((anchor & 1) != 0 && (anchor & 2) == 0) {
            side = TOP;
        }

        set_anchor (window, side, true);
        return true;
    }

    public void set_layer_hide_mode (Meta.Window window, PanelHideMode hide_mode) {
        if (ensure_layer_panel (window)) {
            panel_windows[window].hide_mode = hide_mode;
        }
    }

    public void set_layer_content_insets (Meta.Window window, int left, int right, int top, int bottom) {
        if (ensure_layer_panel (window)) {
            panel_windows[window].set_content_insets (left, right, top, bottom);
        }
    }

    public void request_layer_visible_in_multitasking_view (Meta.Window window) {
        if (ensure_layer_panel (window)) {
            panel_windows[window].request_visible_in_multitasking_view ();
        }
    }

    /** Where the Dock is when it is shown, which hiding does not change. */
    public Mtk.Rectangle? get_dock_frame () {
        foreach (var panel in panel_windows.get_values ()) {
            if (panel.anchor == PanelAnchor.BOTTOM) {
                return panel.window.get_frame_rect ();
            }
        }

        return null;
    }

    /** Makes a layer surface of another client part of the top panel. See PanelAttachment. */
    public void attach_to_panel (Meta.Window window) {
        if (window in panel_attachments || window in panel_windows) {
            return;
        }

        uint layer, anchor, exclusive_edge, keyboard_interactivity;
        int exclusive_zone;
        if (!get_layer_shell_info (window, out layer, out anchor, out exclusive_zone, out exclusive_edge, out keyboard_interactivity)) {
            warning ("Tried to attach a surface to the panel that is not a layer surface.");
            return;
        }

        panel_attachments[window] = new PanelAttachment (window);

        window.unmanaging.connect ((_window) => {
            var attachment = panel_attachments[_window];
            if (attachment != null) {
                attachment.release ();
                panel_attachments.remove (_window);
            }
        });
        window.position_changed.connect (update_panel_attachments);

        update_panel_attachments ();
    }

    private void update_panel_attachments () {
        foreach (var attachment in panel_attachments.get_values ()) {
            Meta.WindowActor? panel_actor = null;
            foreach (var panel in panel_windows.get_values ()) {
                if (panel.anchor == PanelAnchor.TOP && panel.window.get_monitor () == attachment.window.get_monitor ()) {
                    panel_actor = (Meta.WindowActor?) panel.window.get_compositor_private ();
                    break;
                }
            }

            attachment.set_panel (panel_actor);
        }
    }

    public void make_centered (Meta.Window window) requires (!is_itself_shell_window (window)) {
        positioned_windows[window] = new ExtendedBehaviorWindow (window);

        // connect_after so we make sure that any queued move is unqueued
        window.unmanaging.connect_after ((_window) => positioned_windows.remove (_window));
    }

    public void make_modal (Meta.Window window, bool dim) requires (window in positioned_windows) {
        positioned_windows[window].make_modal (dim);

        wm.override_window_group (window, MODAL);
    }

    public void make_monitor_label (Meta.Window window, int monitor_index) requires (!is_itself_shell_window (window)) {
        if (monitor_index < 0 || monitor_index > wm.get_display ().get_n_monitors ()) {
            warning ("Invalid monitor index provided: %d", monitor_index);
            return;
        }

        window.set_type (DOCK);

        monitor_label_windows[window] = new MonitorLabelWindow (window, monitor_index);

        wm.override_window_group (window, DESKTOP_SHELL);

        // connect_after so we make sure that any queued move is unqueued
        window.unmanaging.connect_after ((_window) => monitor_label_windows.remove (_window));
    }

    /**
     * Puts a layer-shell surface on the desktop: below every window, on all workspaces. Mutter makes it the size of
     * its output, and the client picks the output. Mutter already keeps desktop windows out of the window switcher
     * and the Dock, so it isn't treated as a shell window.
     */
    public void make_layer_desktop (Meta.Window window) {
        uint layer, anchor, exclusive_edge, keyboard_interactivity;
        int exclusive_zone;
        if (!get_layer_shell_info (window, out layer, out anchor, out exclusive_zone, out exclusive_edge, out keyboard_interactivity)) {
            warning ("Tried to make a surface the desktop that is not a layer surface.");
            return;
        }

        add_desktop_window (window);
    }

    private void add_desktop_window (Meta.Window window) {
        if (window in desktop_windows) {
            return;
        }

        window.set_type (DESKTOP);

        desktop_windows[window] = new DesktopWindow (window);

        window.unmanaging.connect_after ((_window) => {
            desktop_windows.remove (_window);
            desktop_windows_changed ();
        });

        desktop_windows_changed ();

        // So that typing works without a click first; mutter doesn't focus desktop windows by itself
        focus_if_unused (window);
        window.shown.connect (focus_if_unused);
    }

    private void focus_if_unused (Meta.Window window) {
        unowned var display = window.get_display ();
        unowned var focused = display.focus_window;
        if (focused == null || is_itself_shell_window (focused)) {
            window.focus (display.get_current_time ());
        }
    }

    public Meta.Window? get_desktop_window (int monitor_index) {
        foreach (var desktop_window in desktop_windows.get_values ()) {
            if (desktop_window.monitor_index == monitor_index) {
                return desktop_window.window;
            }
        }

        return null;
    }

    public void make_ibus_candidate_window (Meta.Window window) requires (ibus_candidate_window == null) {
        ibus_candidate_window = new IBusCandidateWindow (im, window);

        wm.override_window_group (window, OVERLAY);

        window.unmanaged.connect_after (() => ibus_candidate_window = null);
    }

    /**
     * Starts the greeter in lock mode inside this session. It authenticates the current user via PAM
     * and unlocks the session through logind. Replaces switching to a display manager greeter.
     */
    public void start_lock_client () {
        if (lock_client != null) {
            return;
        }

        lock_client = new ManagedClient (wm.get_display (), { "com.oculusdesktop.greeter", "--lock" }, false);
    }

    public void stop_lock_client () {
        if (lock_client == null) {
            return;
        }

        lock_client.stop ();
        lock_client = null;
    }

    public void make_greeter (Meta.Window window) {
        window.set_type (DESKTOP);

        wm.override_window_group (window, LOCK_SCREEN);

        // Mutter does not give keyboard focus to desktop windows when they map
        window.shown.connect ((_window) => _window.focus (_window.display.get_current_time ()));
        if (window.mapped) {
            window.focus (window.display.get_current_time ());
        }

        Afterimage.get_default ()?.login_window_ready (window);
    }

    public void make_osk_window (Meta.Window window) requires (osk_window == null) {
        osk_window = new OSKWindow (im, window);

        wm.override_window_group (window, OVERLAY);

        window.unmanaged.connect_after (() => osk_window = null);
    }

    public void propagate (UpdateType update_type, GestureAction action, double progress) {
        foreach (var window in positioned_windows.get_values ()) {
            window.propagate (update_type, action, progress);
        }

        foreach (var window in panel_windows.get_values ()) {
            window.propagate (update_type, action, progress);
        }
    }

    public bool is_itself_shell_window (Meta.Window window) {
        return (
            (window in positioned_windows && positioned_windows[window].modal) ||
            (window in panel_windows) ||
            (window in layer_shell_windows) ||
            (window in monitor_label_windows) ||
            NotificationStack.is_notification (window) ||
            window == ibus_candidate_window?.window ||
            window == osk_window?.window
        );
    }

    /**
     * Whether the given window is a shell window. A shell window is a window that's
     * part of the desktop shell itself and should be completely ignored by other components.
     * It is entirely managed by Gala, always above everything else, and manages hiding
     * in e.g. multitasking view itself. This also applies to transient windows of shell windows.
     * Note that even if `false` is returned the window might still be in part managed by gala
     * e.g. for centered windows.
     */
    public bool is_shell_window (Meta.Window window) {
        bool positioned = is_itself_shell_window (window);
        window.foreach_ancestor ((ancestor) => {
            if (is_itself_shell_window (ancestor)) {
                positioned = true;
            }

            return !positioned;
        });

        return positioned;
    }

    public bool is_system_modal_dimmed (Meta.Window window) requires (
        window in positioned_windows && positioned_windows[window].modal
    ) {
        return positioned_windows[window].dim;
    }
}
