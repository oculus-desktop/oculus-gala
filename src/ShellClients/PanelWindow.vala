/*
 * Copyright 2024-2025 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class Gala.PanelWindow : ShellWindow, RootTarget {
    private static HashTable<Meta.Window, Meta.Strut?> window_struts = new HashTable<Meta.Window, Meta.Strut?> (null, null);

    /**
     * Panels that are out of the way of a game that fills the display. While there are any, the struts are not
     * applied, so a maximized game (Wine games maximize themselves instead of going fullscreen) gets the whole display.
     */
    private static HashTable<Meta.Window, bool> struts_suspended_by = new HashTable<Meta.Window, bool> (null, null);

    public Clutter.Actor? actor { get { return (Clutter.Actor) window.get_compositor_private (); } }
    public WindowManager wm { get; construct; }
    public PanelAnchor anchor { get; construct set; }

    /** The window is a layer-shell surface, which gives its own exclusive zone (see LayerShellWindow) as the strut. */
    public bool layer_shell { get; construct; default = false; }

    private PanelHideMode _hide_mode;
    public PanelHideMode hide_mode {
        get {
            return _hide_mode;
        }
        set {
            _hide_mode = value;

            if (value == NEVER) {
                make_exclusive ();
            } else {
                unmake_exclusive ();
            }
        }
    }

    private Mtk.Rectangle content_insets;

    /**
     * Layer-shell panels can have transparent room around what is visible. These tell how much, so the shell
     * works with the visible panel (when windows overlap it, how far it slides).
     */
    public void set_content_insets (int left, int right, int top, int bottom) {
        content_insets = { left, top, right, bottom }; // x = left, y = top, width = right, height = bottom
        update_target ();
    }

    /** The frame of the window without the transparent room around the panel */
    private Mtk.Rectangle get_panel_rect () {
        var rect = window.get_frame_rect ();
        rect.x += content_insets.x;
        rect.y += content_insets.y;
        rect.width -= content_insets.x + content_insets.width;
        rect.height -= content_insets.y + content_insets.height;
        return rect;
    }

    public bool visible_in_multitasking_view { get; private set; default = false; }

    private GestureController user_gesture_controller;
    private HideTracker hide_tracker;
    private GestureController workspace_gesture_controller;
    private WorkspaceHideTracker workspace_hide_tracker;

    private bool starting = true;

    private static GLib.Settings? behavior_settings;

    /** Emitted when the display this panel belongs on may have changed. */
    public signal void target_monitor_changed ();

    public PanelWindow (WindowManager wm, Meta.Window window, PanelAnchor anchor, bool layer_shell = false) {
        Object (wm: wm, window: window, anchor: anchor, layer_shell: layer_shell);
    }

    construct {
        window.unmanaging.connect (() => {
            var changed = window_struts.remove (window);
            changed = struts_suspended_by.remove (window) || changed;
            if (changed) {
                update_struts ();
            }
        });

        notify["anchor"].connect (position_window);

        // The dock can be put on another display; the top panel always stays on the primary one
        if (behavior_settings == null) {
            behavior_settings = new GLib.Settings ("io.elementary.desktop.wm.behavior");
        }
        behavior_settings.changed["dock-monitor"].connect (on_target_monitor_changed);
        window.display.get_context ().get_backend ().get_monitor_manager ().monitors_changed.connect (on_target_monitor_changed);

        unowned var workspace_manager = window.display.get_workspace_manager ();
        workspace_manager.workspace_added.connect (update_strut);
        workspace_manager.workspace_removed.connect (update_strut);

        window.size_changed.connect (update_strut);
        window.position_changed.connect (update_strut);

        user_gesture_controller = new GestureController (CUSTOM) {
            progress = 1.0
        };

        hide_tracker = new HideTracker (wm.get_display (), this);
        hide_tracker.hide.connect (hide);
        hide_tracker.show.connect (show);

        workspace_gesture_controller = new GestureController (CUSTOM) {
            progress = 1.0
        };

        workspace_hide_tracker = new WorkspaceHideTracker (window.display, update_overlap);
        workspace_hide_tracker.switching_workspace_progress_updated.connect ((value) => workspace_gesture_controller.progress = value);
        workspace_hide_tracker.window_state_changed_progress_updated.connect (workspace_gesture_controller.goto);

        window.size_changed.connect (update_target);
        notify["anchor"].connect (update_target);
        update_target ();

        add_gesture_controller (user_gesture_controller);
        add_gesture_controller (workspace_gesture_controller);

        var window_actor = (Meta.WindowActor) window.get_compositor_private ();

        window_actor.notify["width"].connect (update_clip);
        window_actor.notify["height"].connect (update_clip);
        window_actor.notify["translation-y"].connect (update_clip);
        notify["anchor"].connect (update_clip);
    }

    public void request_visible_in_multitasking_view () {
        visible_in_multitasking_view = true;
        actor.add_action (new DragDropAction (DESTINATION, "multitaskingview-window"));
    }

    public void animate_start () {
        starting = false;
        workspace_hide_tracker.recalculate_all_workspaces ();
    }

    protected override double get_hidden_progress () {
        var user_workspace_hidden_progress = double.min (
            user_gesture_controller.progress,
            workspace_gesture_controller.progress
        );

        if (visible_in_multitasking_view) {
            return double.min (user_workspace_hidden_progress, 1 - base.get_hidden_progress ());
        } else {
            return double.max (user_workspace_hidden_progress, base.get_hidden_progress ());
        }
    }

    public double get_distance (GestureAction action) {
        return get_panel_rect ().height + content_insets.height;
    }

    public override void propagate (GestureTarget.UpdateType update_type, GestureAction action, double progress) {
        workspace_hide_tracker.update (update_type, action, progress);
        base.propagate (update_type, action, progress);
    }

    private void hide () {
        user_gesture_controller.goto (1);
    }

    private void show () {
        user_gesture_controller.goto (0);
    }

    private bool update_overlap (Meta.Workspace workspace) {
        if (starting) {
            return true;
        }

        var overlap = false;
        var focus_overlap = false;
        var focus_maximized_overlap = false;
        var focus_fullscreen_overlap = false;
        var game_covers_display = false;

        Meta.Window? normal_mru_window, any_mru_window;
        normal_mru_window = InternalUtils.get_mru_window (workspace, out any_mru_window);

        foreach (var window in workspace.list_windows ()) {
            if (window == this.window) {
                continue;
            }

            if (window.minimized) {
                continue;
            }

            var type = window.get_window_type ();
            if (type == DESKTOP || type == DOCK || type == MENU || type == SPLASHSCREEN) {
                continue;
            }

            // A game that fills the display without the fullscreen state sits next to the panel (the struts keep
            // it there), but the panel and the dock still step aside for it while it is the window in use
            if ((window == normal_mru_window || window == any_mru_window)
                && Utils.is_effectively_fullscreen (window)
                && Utils.get_window_monitor (window) == get_target_monitor ()) {
                game_covers_display = true;
            }

            if (!get_panel_rect ().overlap (window.get_frame_rect ())) {
                continue;
            }

            overlap = true;

            if (window != normal_mru_window && window != any_mru_window) {
                continue;
            }

            focus_overlap = true;
            focus_maximized_overlap = window.maximized_vertically;
            focus_fullscreen_overlap = Utils.is_effectively_fullscreen (window);
        }

        if (workspace == window.display.get_workspace_manager ().get_active_workspace ()) {
            set_struts_suspended (game_covers_display);
        }

        if (game_covers_display) {
            return true;
        }

        switch (hide_mode) {
            case MAXIMIZED_FOCUS_WINDOW: return focus_maximized_overlap;
            case OVERLAPPING_FOCUS_WINDOW: return focus_overlap;
            case OVERLAPPING_WINDOW: return overlap;
            case ALWAYS: return true;
            case NEVER: return focus_fullscreen_overlap;
        }

        return false;
    }

    private void set_struts_suspended (bool suspended) {
        if (suspended == struts_suspended_by.contains (window)) {
            return;
        }

        if (suspended) {
            struts_suspended_by[window] = true;
        } else {
            struts_suspended_by.remove (window);
        }

        update_struts ();
    }

    private void make_exclusive () {
        update_strut ();
    }

    private void update_strut () {
        if (hide_mode != NEVER || layer_shell) {
            return;
        }

        Meta.Strut strut = {
            window.get_frame_rect (),
            side_from_anchor (anchor)
        };

        window_struts[window] = strut;

        update_struts ();
    }

    private void update_struts () {
        apply_struts (wm.get_display ());
    }

    /** Sets the strut reserved by a window on every workspace, or removes it if null. Also used for layer surfaces. */
    public static void set_window_strut (Meta.Display display, Meta.Window window, Meta.Strut? strut) {
        // The static table is created with the class, which may not be in use yet (layer-shell windows come first)
        typeof (PanelWindow).class_ref ();

        if (strut == null) {
            if (!window_struts.remove (window)) {
                return;
            }
        } else {
            window_struts[window] = strut;
        }

        apply_struts (display);
    }

    private static void apply_struts (Meta.Display display) {
        var list = new SList<Meta.Strut?> ();

        if (struts_suspended_by.size () == 0) {
            foreach (var window_strut in window_struts.get_values ()) {
                list.append (window_strut);
            }
        }

        foreach (var workspace in display.get_workspace_manager ().get_workspaces ()) {
            workspace.set_builtin_struts (list);
        }
    }

    private void unmake_exclusive () {
        if (window in window_struts) {
            window_struts.remove (window);
            update_struts ();
        }
    }

    private Meta.Side side_from_anchor (PanelAnchor anchor) {
        switch (anchor) {
            case BOTTOM:
                return BOTTOM;

            case LEFT:
                return LEFT;

            case RIGHT:
                return RIGHT;

            default:
                return TOP;
        }
    }

    protected override void position_window () {
        // Mutter places layer-shell windows from their anchors, the client picks the output
        if (layer_shell) {
            return;
        }

        base.position_window ();
    }

    private void on_target_monitor_changed () {
        position_window ();
        target_monitor_changed ();
    }

    /** The display this panel is on: the primary one, or for the dock the one chosen in Settings if it is connected. */
    public int get_target_monitor () {
        unowned var display = window.display;
        int primary = display.get_primary_monitor ();

        if (anchor != BOTTOM || behavior_settings == null) {
            return primary;
        }

        var connector = behavior_settings.get_string ("dock-monitor");
        if (connector == "") {
            return primary;
        }

        var index = display.get_context ().get_backend ().get_monitor_manager ().get_monitor_for_connector (connector);
        return index >= 0 && index < display.get_n_monitors () ? index : primary;
    }

    protected override void get_window_position (Mtk.Rectangle window_rect, out int x, out int y) {
        var monitor_rect = window.display.get_monitor_geometry (get_target_monitor ());
        switch (anchor) {
            case TOP:
                x = monitor_rect.x + (monitor_rect.width - window_rect.width) / 2;
                y = monitor_rect.y;
                break;

            case BOTTOM:
                x = monitor_rect.x + (monitor_rect.width - window_rect.width) / 2;
                y = monitor_rect.y + monitor_rect.height - window_rect.height;
                break;

            default:
                warning ("Unsupported anchor %s for PanelWindow", anchor.to_string ());
                x = 0;
                y = 0;
                break;
        }
    }

    private void update_target () {
        var rect = get_panel_rect ();
        var to_value = anchor == TOP ? -(rect.height + content_insets.y) : rect.height + content_insets.height;
        hide_target = new PropertyTarget (CUSTOM, actor, "translation-y", typeof (float), 0f, (float) to_value);

        workspace_hide_tracker.recalculate_all_workspaces ();
    }

    private void update_clip () {
        var monitor_geom = window.display.get_monitor_geometry (Utils.get_window_monitor (window));
        var window_actor = (Meta.WindowActor) window.get_compositor_private ();

        var y = window_actor.y + window_actor.translation_y;

        if (y + window_actor.height > monitor_geom.y + monitor_geom.height) {
            window_actor.set_clip (0, 0, window_actor.width, monitor_geom.y + monitor_geom.height - y);
        } else if (y < monitor_geom.y) {
            window_actor.set_clip (0, monitor_geom.y - y, window_actor.width, window_actor.height);
        } else {
            window_actor.remove_clip ();
        }
    }
}
