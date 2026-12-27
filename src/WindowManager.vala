//
//  Copyright (C) 2012-2014 Tom Beckmann, Rico Tzschichholz
//                2025-2026 elementary, Inc.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

namespace Gala {
    public class WindowManagerGala : Meta.Plugin, WindowManager {
        private class SizeChangeInfo {
            public Meta.SizeChange change;
            public Mtk.Rectangle old_rect;
            public Clutter.Actor snapshot;

            public SizeChangeInfo (Meta.SizeChange change, Mtk.Rectangle old_rect, Clutter.Actor snapshot) {
                this.change = change;
                this.old_rect = old_rect;
                this.snapshot = snapshot;
            }
        }

        private const string OPEN_MULTITASKING_VIEW = "dbus-send --session --dest=com.oculusdesktop.gala --print-reply /com/oculusdesktop/gala com.oculusdesktop.gala.PerformAction int32:1";
        private const string OPEN_APPLICATIONS_MENU = "com.oculusdesktop.wingpanel --toggle-indicator=app-launcher";

        /**
         * {@inheritDoc}
         */
        public Clutter.Actor ui_group { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Clutter.Stage stage { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Clutter.Actor window_group { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Clutter.Actor top_window_group { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Meta.BackgroundGroup background_group { get; protected set; }

        private LayoutManager layout_manager;

        public ScreenSaverManager? screensaver { get; private set; }

        private HotCornerManager? hot_corner_manager = null;

        private KeyboardManager keyboard_manager;

        private InputMethod input_method;

        public WindowTracker? window_tracker { get; private set; }
        private UsageReporter? usage_reporter;
        private ActivityReporter? activity_reporter;

        private WindowMover window_mover;
        private Gee.ArrayList<Meta.Window> windows_hidden_by_toggle = new Gee.ArrayList<Meta.Window> ();

        private FilterManager filter_manager;

        private NotificationsManager notifications_manager;
        private VrrManager vrr_manager; // Oculus: variable refresh rate policy

        private ScreenshotManager screenshot_manager;

        /**
         * Allow to zoom in/out the entire desktop.
         */
        private Zoom? zoom = null;

        private Clutter.Actor? tile_preview;

        private DaemonManager daemon_manager;

        private WindowMenuManager window_menu_manager;

        private NotificationStack notification_stack;

        private LockScreenManager lock_screen_manager;

        private Gee.LinkedList<ModalProxy> modal_stack = new Gee.LinkedList<ModalProxy> ();
        // The last window a modal let have the keyboard, such as the lock screen's password prompt
        private Meta.Window? modal_focus_window = null;
        private uint focus_window_changed_id = 0;

        private Gee.HashSet<Meta.WindowActor> minimizing = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.WindowActor> mapping = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.WindowActor> destroying = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.WindowActor> unminimizing = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashMap<Meta.WindowActor, SizeChangeInfo> pending_size_change = new Gee.HashMap<Meta.WindowActor, SizeChangeInfo> ();
        private Gee.HashSet<Meta.WindowActor> changing_size = new Gee.HashSet<Meta.WindowActor> ();

        private GLib.Settings behavior_settings;
        private Tiling.TilingManager tiling_manager;
        private FocusBorder focus_border;

        private Gee.Map<Meta.Window, WindowGroup> overridden_window_group = new Gee.HashMap<Meta.Window, WindowGroup> ();

        construct {
            behavior_settings = new GLib.Settings ("io.elementary.desktop.wm.behavior");

            //Make it start watching the settings daemon bus
            Drawing.StyleManager.get_instance ();
        }

        public override void start () {
            input_method = new InputMethod (get_display ());
            Utils.get_clutter_backend_from_display (get_display ()).set_input_method (input_method);
            ShellClientsManager.init (this, input_method);
            BlurManager.init (this);
            focus_border = new FocusBorder (get_display ());
            vrr_manager = new VrrManager (get_display ());
            daemon_manager = new DaemonManager (get_display ());
            window_menu_manager = new WindowMenuManager (this, daemon_manager);
            ServerTitlebar.window_menu_manager = window_menu_manager;

            show_stage ();

            init_a11y ();

            AccessDialog.watch_portal ();

            filter_manager = new FilterManager (this);
            notifications_manager = new NotificationsManager ();
            screenshot_manager = new ScreenshotManager (this, notifications_manager, filter_manager);
            DBus.init (this, notifications_manager, screenshot_manager, layout_manager.window_overview);

            unowned Meta.Display display = get_display ();
#if !HAS_MUTTER51
            display.gl_video_memory_purged.connect (() => {
                Meta.Background.refresh_all ();
            });
#endif

            display.notify["focus-window"].connect (queue_focus_window_changed);

#if WITH_SYSTEMD
            display.init_xserver.connect ((task) => {
                start_x11_services.begin (task);
                return true;
            });
#endif
        }

#if WITH_SYSTEMD
        private async void start_x11_services (GLib.Task task) {
            try {
                var session_bus = yield GLib.Bus.@get (GLib.BusType.SESSION);
                yield session_bus.call (
                    "org.freedesktop.systemd1",
                    "/org/freedesktop/systemd1",
                    "org.freedesktop.systemd1.Manager",
                    "StartUnit",
                    new GLib.Variant ("(ss)", "gnome-session-x11-services-ready.target", "fail"),
                    new GLib.VariantType ("(o)"),
                    GLib.DBusCallFlags.NONE,
                    -1
                );
            } catch (Error e) {
                critical (e.message);
            } finally {
                task.return_boolean (true);
            }
        }
#endif

        private void show_stage () {
            unowned Meta.Display display = get_display ();

            WindowListener.init (display);
            keyboard_manager = new KeyboardManager (display);
            window_tracker = new WindowTracker ();
            WindowStateSaver.init (window_tracker);
            window_tracker.init (display);

            if (!SessionSettings.is_greeter ()) {
                usage_reporter = new UsageReporter (display, window_tracker);
                activity_reporter = new ActivityReporter (window_tracker);
            }
            WindowAttentionTracker.init (display);
            window_mover = new WindowMover (display, WindowListener.get_default ());

            notification_stack = new NotificationStack (display);

            unowned var laters = display.get_compositor ().get_laters ();
            laters.add (Meta.LaterType.BEFORE_REDRAW, () => {
                WorkspaceManager.init (this);
                return false;
            });

            /* First create the layout manager. That will set up the initial structure
               with the stage and UI group that we need for the properties on the WM */
            layout_manager = new LayoutManager (display, daemon_manager);

            stage = layout_manager.stage;
            ui_group = layout_manager.ui_group;
            window_group = layout_manager.window_group;
            top_window_group = layout_manager.top_window_group;
            background_group = layout_manager.background_group;

            // Initialize plugins. The layout manager will get overridden components from the
            // plugin manager
            unowned var plugin_manager = PluginManager.get_default ();
            plugin_manager.initialize (this);

            /* Then once we have the layout structures that we expose to widgets
               and initialized the plugins, init the rest of the UI */
            layout_manager.init_ui (this);

            lock_screen_manager = new LockScreenManager (layout_manager.lock_screen);
            Afterimage.init (this, layout_manager.lock_screen);
            ShutdownFade.init (display, stage);

            screensaver = new ScreenSaverManager (layout_manager.session_locker);

            layout_manager.session_locker.notify["in-greeter"].connect (() => {
                var in_greeter = layout_manager.session_locker.in_greeter;
                lock_screen_manager.manually_locked = in_greeter;

                if (in_greeter) {
                    ShellClientsManager.get_instance ().start_lock_client ();
                } else {
                    ShellClientsManager.get_instance ().stop_lock_client ();
                }
            });

            /*keybindings*/
            var keybinding_settings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
            carry_over_workspace_end_keybindings (keybinding_settings);

            display.add_keybinding ("switch-to-workspace-first", keybinding_settings, IGNORE_AUTOREPEAT, handle_switch_to_workspace_end);
            display.add_keybinding ("switch-to-workspace-end", keybinding_settings, IGNORE_AUTOREPEAT, handle_switch_to_workspace_end);
            display.add_keybinding ("move-to-workspace-first", keybinding_settings, IGNORE_AUTOREPEAT, handle_move_to_workspace_end);
            display.add_keybinding ("move-to-workspace-end", keybinding_settings, IGNORE_AUTOREPEAT, handle_move_to_workspace_end);
            display.add_keybinding ("cycle-workspaces-next", keybinding_settings, NONE, handle_cycle_workspaces);
            display.add_keybinding ("cycle-workspaces-previous", keybinding_settings, NONE, handle_cycle_workspaces);
            display.add_keybinding ("panel-main-menu", keybinding_settings, IGNORE_AUTOREPEAT, handle_applications_menu);
            display.add_keybinding ("terminal", keybinding_settings, IGNORE_AUTOREPEAT, () => launch_action (ActionKeys.TERMINAL_ACTION));
            // Oculus Desktop: the coding agent (oculus-agent), in a terminal
            display.add_keybinding ("ai-agent", keybinding_settings, IGNORE_AUTOREPEAT, launch_ai_agent);

            // NON_MASKABLE: games that grab the keyboard must not be able to swallow this one
            display.add_keybinding ("minimize-all", keybinding_settings, IGNORE_AUTOREPEAT | NON_MASKABLE, toggle_minimize_all_windows);

            display.add_keybinding ("toggle-multitasking-view", keybinding_settings, IGNORE_AUTOREPEAT, layout_manager.multitasking_view.toggle);

            display.add_keybinding ("expose-all-windows", keybinding_settings, IGNORE_AUTOREPEAT, layout_manager.window_overview.toggle);

            /*auto-tiling*/
            tiling_manager = new Tiling.TilingManager (display, Tiling.TilingSettings.from_gsettings (behavior_settings));
            var tiling_dbus = new Tiling.TilingDBus (tiling_manager);
            Bus.own_name (
                SESSION, "com.oculusdesktop.gala.Tiling", NONE, null,
                (connection, name) => {
                    try {
                        connection.register_object ("/com/oculusdesktop/gala/Tiling", tiling_dbus);
                    } catch (Error e) {
                        warning (e.message);
                    }
                },
                (connection, name) => warning ("DBus: Lost name %s", name)
            );
            // The overview reads window sizes and reacts to them, so keep windows still while it is open
            layout_manager.multitasking_view.notify["opened"].connect (update_tiling_suspended);
            layout_manager.window_overview.notify["visible"].connect (update_tiling_suspended);

            display.add_keybinding ("tiling-toggle", keybinding_settings, IGNORE_AUTOREPEAT, () => {
                tiling_manager.toggle (get_display ().get_workspace_manager ().get_active_workspace ());
            });
            display.add_keybinding ("tiling-float", keybinding_settings, IGNORE_AUTOREPEAT, () => {
                unowned var focused = get_display ().focus_window;
                if (focused != null) {
                    tiling_manager.toggle_floating (focused);
                }
            });
            display.add_keybinding ("tiling-stack", keybinding_settings, IGNORE_AUTOREPEAT, () => {
                unowned var focused = get_display ().focus_window;
                if (focused != null) {
                    tiling_manager.toggle_stack (focused);
                }
            });
            display.add_keybinding ("tiling-stack-next", keybinding_settings, IGNORE_AUTOREPEAT, () => {
                unowned var focused = get_display ().focus_window;
                if (focused != null) {
                    tiling_manager.cycle_stack (focused, 1);
                }
            });
            display.add_keybinding ("tiling-stack-previous", keybinding_settings, IGNORE_AUTOREPEAT, () => {
                unowned var focused = get_display ().focus_window;
                if (focused != null) {
                    tiling_manager.cycle_stack (focused, -1);
                }
            });
            foreach (var direction in new string[] { "left", "right", "up", "down" }) {
                var tile_direction = Tiling.Direction.LEFT;
                switch (direction) {
                    case "right": tile_direction = Tiling.Direction.RIGHT; break;
                    case "up": tile_direction = Tiling.Direction.UP; break;
                    case "down": tile_direction = Tiling.Direction.DOWN; break;
                    default: break;
                }

                display.add_keybinding ("tiling-focus-" + direction, keybinding_settings, IGNORE_AUTOREPEAT, () => {
                    unowned var focused = get_display ().focus_window;
                    if (focused != null) {
                        tiling_manager.focus_direction (focused, tile_direction);
                    }
                });
                display.add_keybinding ("tiling-move-" + direction, keybinding_settings, IGNORE_AUTOREPEAT, () => {
                    unowned var focused = get_display ().focus_window;
                    if (focused != null) {
                        tiling_manager.move_direction (focused, tile_direction);
                    }
                });
                display.add_keybinding ("tiling-resize-" + direction, keybinding_settings, NONE, () => {
                    unowned var focused = get_display ().focus_window;
                    if (focused != null) {
                        tiling_manager.resize_direction (focused, tile_direction);
                    }
                });
            }
            display.add_keybinding ("tiling-flip", keybinding_settings, IGNORE_AUTOREPEAT, () => {
                unowned var focused = get_display ().focus_window;
                if (focused != null) {
                    tiling_manager.flip (focused);
                }
            });

            display.overlay_key.connect (() => {
                launch_action (ActionKeys.OVERLAY_ACTION);
            });

            Meta.KeyBinding.set_custom_handler ("toggle-recording", () => {
                launch_action (ActionKeys.TOGGLE_RECORDING_ACTION);
            });

            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-up", () => {});
            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-down", () => {});
            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-left", handle_switch_to_workspace);
            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-right", handle_switch_to_workspace);

            Meta.KeyBinding.set_custom_handler ("move-to-workspace-up", () => {});
            Meta.KeyBinding.set_custom_handler ("move-to-workspace-down", () => {});
            Meta.KeyBinding.set_custom_handler ("move-to-workspace-left", handle_move_to_workspace);
            Meta.KeyBinding.set_custom_handler ("move-to-workspace-right", handle_move_to_workspace);

            for (int i = 1; i < 13; i++) {
                Meta.KeyBinding.set_custom_handler ("switch-to-workspace-%d".printf (i), handle_switch_to_workspace);
                Meta.KeyBinding.set_custom_handler ("move-to-workspace-%d".printf (i), handle_move_to_workspace);
            }

            hot_corner_manager = new HotCornerManager (this, behavior_settings);

            zoom = new Zoom (this);

            var scroll_action = new SuperScrollAction (display);
            scroll_action.triggered.connect (handle_super_scroll);
            stage.add_action_full ("wm-super-scroll-action", CAPTURE, scroll_action);

            display.window_created.connect ((window) =>
                InternalUtils.wait_for_window_actor_visible (window, check_window_group)
            );

            stage.show ();

            plugin_manager.load_waiting_plugins ();

            Idle.add (() => {
                // let the session manager move to the next phase
#if WITH_SYSTEMD
                Systemd.Daemon.notify (true, "READY=1");
#endif
                display.get_context ().notify_ready ();
                return GLib.Source.REMOVE;
            });
        }

        private void update_tiling_suspended () {
            tiling_manager.suspended = layout_manager.multitasking_view.opened || layout_manager.window_overview.visible;
        }

        private void init_a11y () {
            if (!Clutter.get_accessibility_enabled ()) {
                warning ("Clutter has no accessibility enabled");
                return;
            }

            string[] args = {};
            unowned string[] _args = args;
            AtkBridge.adaptor_init (ref _args);
        }

        public void launch_action (string action_key) {
            try {
                var action = behavior_settings.get_string (action_key);
                // Oculus Desktop: with apps on the desktop, the applications menu keys show the desktop
                if (action == OPEN_APPLICATIONS_MENU && toggle_show_desktop ()) {
                    return;
                }

                // Unless a command was set for it, the terminal key opens the default terminal
                if (action_key == ActionKeys.TERMINAL_ACTION && action == "") {
                    launch_default_terminal ();
                    return;
                }

                if (action != null) {
                    Process.spawn_command_line_async (action);
                }
            } catch (Error e) {
                warning (e.message);
            }
        }

        private void launch_ai_agent () {
            // AI is one per-user switch (AI Settings): with it off the shortcut does nothing, and says nothing
            var schemas = SettingsSchemaSource.get_default ();
            if (schemas != null && schemas.lookup ("com.oculusdesktop.ai", true) != null
                && !new GLib.Settings ("com.oculusdesktop.ai").get_boolean ("enabled")) {
                return;
            }

            var agent = new DesktopAppInfo ("com.oculusdesktop.agent.desktop");
            if (agent == null) {
                warning ("The coding agent launcher is not installed");
                return;
            }

            try {
                agent.launch (null, null);
            } catch (Error e) {
                warning (e.message);
            }
        }

        private void launch_default_terminal () throws Error {
            var terminal = Intents.get_default_for_intent ("org.freedesktop.Terminal1", null) ??
                           new DesktopAppInfo ("com.oculusdesktop.terminal.desktop");
            if (terminal == null) {
                warning ("No terminal is installed");
                return;
            }

            terminal.launch (null, null);
        }

        private bool handle_super_scroll (uint32 timestamp, double dx, double dy) {
            if (behavior_settings.get_enum ("super-scroll-action") != 1) {
                return Clutter.EVENT_PROPAGATE;
            }

            var d = dx.abs () > dy.abs () ? dx : dy;

            if (d > 0) {
                switch_to_next_workspace (Meta.MotionDirection.RIGHT, timestamp);
            } else if (d < 0) {
                switch_to_next_workspace (Meta.MotionDirection.LEFT, timestamp);
            }

            return Clutter.EVENT_STOP;
        }

        private Gee.List<unowned Meta.Window> desktop_hidden_windows = new Gee.ArrayList<unowned Meta.Window> ();

        /**
         * Minimizes the windows of the active workspace to reveal the desktop, or brings back the ones it
         * minimized if none are showing. Returns false if nothing is drawn on the desktop for this.
         */
        private bool toggle_show_desktop () {
            unowned var display = get_display ();
            unowned var shell_clients = ShellClientsManager.get_instance ();
            var desktop = shell_clients.get_desktop_window (display.get_primary_monitor ());
            if (desktop == null || !shell_clients.launcher_key_shows_desktop) {
                return false;
            }

            if (layout_manager.multitasking_view.opened) {
                layout_manager.multitasking_view.toggle ();
            }

            unowned var workspace = display.get_workspace_manager ().get_active_workspace ();

            var showing = new SList<Meta.Window> ();
            foreach (unowned var window in workspace.list_windows ()) {
                if (!window.minimized && !window.skip_taskbar && !shell_clients.is_shell_window (window)
                    && (window.window_type == NORMAL || window.window_type == DIALOG || window.window_type == MODAL_DIALOG)) {
                    showing.prepend (window);
                }
            }

            if (showing != null) {
                desktop_hidden_windows.clear ();
                // Bottom to top, so restoring them in this order keeps the stacking
                foreach (unowned var window in display.sort_windows_by_stacking (showing)) {
                    desktop_hidden_windows.add (window);
                    window.unmanaging.connect (forget_hidden_window);
                    window.minimize ();
                }

                desktop.focus (display.get_current_time ());
                return true;
            }

            var restored = false;
            foreach (unowned var window in desktop_hidden_windows.to_array ()) {
                if (window.located_on_workspace (workspace)) {
                    forget_hidden_window (window);
                    window.unminimize ();
                    window.activate (display.get_current_time ());
                    restored = true;
                }
            }

            if (!restored) {
                desktop.focus (display.get_current_time ());
            }

            return true;
        }

        private void forget_hidden_window (Meta.Window window) {
            window.unmanaging.disconnect (forget_hidden_window);
            desktop_hidden_windows.remove (window);
        }

        [CCode (cname = "meta_window_minimize_forced", cheader_filename = "oculus-mutter-compat.h")]
        private extern static void minimize_forced (Meta.Window window);

        /**
         * Minimizes every window on every workspace, including fullscreen ones and games that do not offer a
         * minimize function. Pressed again, it brings back the windows it hid.
         */
        private void toggle_minimize_all_windows () {
            if (!windows_hidden_by_toggle.is_empty) {
                restore_windows_hidden_by_toggle ();
                return;
            }

            unowned var display = get_display ();

            var windows = new SList<Meta.Window> ();
            foreach (unowned var window in display.list_all_windows ()) {
                if (window.minimized || window.is_override_redirect ()
                    || ShellClientsManager.get_instance ().is_shell_window (window)) {
                    continue;
                }

                // Some windows ask to stay out of the taskbar; a game that does so is still what the user sees
                if (window.skip_taskbar && !Utils.is_effectively_fullscreen (window)) {
                    continue;
                }

                // Dialogs with a parent are hidden along with it
                if (window.window_type == NORMAL
                    || ((window.window_type == DIALOG || window.window_type == MODAL_DIALOG) && window.get_transient_for () == null)) {
                    windows.prepend (window);
                }
            }

            // Bottom to top, so focus does not jump from window to window on the way down
            foreach (unowned var window in display.sort_windows_by_stacking (windows)) {
                windows_hidden_by_toggle.add (window);
                window.notify["minimized"].connect (on_hidden_window_minimized_changed);
                window.unmanaged.connect (on_hidden_window_unmanaged);

                if (window.can_minimize ()) {
                    window.minimize ();
                } else {
                    minimize_forced (window);
                }
            }
        }

        private void restore_windows_hidden_by_toggle () {
            var windows = windows_hidden_by_toggle;
            windows_hidden_by_toggle = new Gee.ArrayList<Meta.Window> ();

            Meta.Window? last = null;
            foreach (var window in windows) {
                window.notify["minimized"].disconnect (on_hidden_window_minimized_changed);
                window.unmanaged.disconnect (on_hidden_window_unmanaged);

                if (window.minimized) {
                    window.unminimize ();
                    last = window;
                }
            }

            // The window that was on top gets the focus back
            if (last != null) {
                last.activate (get_display ().get_current_time ());
            }
        }

        /** The user brought one of the hidden windows back by hand: that is no longer a hide-all to undo. */
        private void on_hidden_window_minimized_changed (Object obj, ParamSpec pspec) {
            var window = (Meta.Window) obj;
            if (window.minimized) {
                return;
            }

            forget_hidden_windows ();
        }

        private void on_hidden_window_unmanaged (Meta.Window window) {
            window.notify["minimized"].disconnect (on_hidden_window_minimized_changed);
            window.unmanaged.disconnect (on_hidden_window_unmanaged);
            windows_hidden_by_toggle.remove (window);
        }

        private void forget_hidden_windows () {
            foreach (var window in windows_hidden_by_toggle) {
                window.notify["minimized"].disconnect (on_hidden_window_minimized_changed);
                window.unmanaged.disconnect (on_hidden_window_unmanaged);
            }

            windows_hidden_by_toggle.clear ();
        }

        private void handle_cycle_workspaces (Meta.Display display, Meta.Window? window, Clutter.KeyEvent? event,
            Meta.KeyBinding binding) {
            var direction = (binding.get_name () == "cycle-workspaces-next" ? 1 : -1);
            unowned var manager = display.get_workspace_manager ();
            var active_workspace_index = manager.get_active_workspace_index ();
            var index = active_workspace_index + direction;

            if (index < 0) {
                index = manager.get_n_workspaces () - 2;
            } else if (index > manager.get_n_workspaces () - 2) {
                index = 0;
            }

            if (active_workspace_index != index) {
                var timestamp = event != null ? event.get_time () : Meta.CURRENT_TIME;
                manager.get_workspace_by_index (index).activate (timestamp);
            } else {
                InternalUtils.bell_notify (display);
            }
        }

        private void handle_move_to_workspace (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            if (window == null) {
                return;
            }

            unowned var name = binding.get_name () ;
            unowned var workspace_manager = display.get_workspace_manager ();
            unowned var active_workspace = workspace_manager.get_active_workspace ();
            unowned Meta.Workspace? target_workspace = null;

            if (name == "move-to-workspace-left" || name == "move-to-workspace-right") {
                var direction = (name == "move-to-workspace-left" ? Meta.MotionDirection.LEFT : Meta.MotionDirection.RIGHT);
                target_workspace = active_workspace.get_neighbor (direction);
            } else {
                var workspace_number = int.parse (name.offset ("move-to-workspace-".length)) - 1;
                var workspace_index = workspace_number.clamp (0, workspace_manager.n_workspaces - 1);

                target_workspace = workspace_manager.get_workspace_by_index (workspace_index);
            }

            if (target_workspace != null) {
                var timestamp = event != null ? event.get_time () : Meta.CURRENT_TIME;
                move_window (window, target_workspace, timestamp);
            }
        }

        // Shortcuts saved under the names that Mutter owns were never bound. Each is moved to the new name once,
        // unless one has been chosen there.
        internal static void carry_over_workspace_end_keybindings (GLib.Settings settings) {
            string[] actions = { "switch-to-workspace", "move-to-workspace" };
            foreach (unowned var action in actions) {
                var saved = settings.get_user_value (action + "-last");
                if (saved == null) {
                    continue;
                }

                if (settings.get_user_value (action + "-end") == null) {
                    settings.set_value (action + "-end", saved);
                }

                settings.reset (action + "-last");
            }
        }

        private void handle_move_to_workspace_end (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            // Mutter passes a window to per-window keybindings only, which the ones added by gala are not
            unowned var moved = window ?? display.focus_window;
            if (moved == null) {
                return;
            }

            var timestamp = event != null ? event.get_time (): Meta.CURRENT_TIME;
            unowned Meta.WorkspaceManager manager = display.get_workspace_manager ();
            var index = (binding.get_name () == "move-to-workspace-first" ? 0 : manager.get_n_workspaces () - 1);
            unowned var workspace = manager.get_workspace_by_index (index);
            moved.change_workspace (workspace);
            workspace.activate_with_focus (moved, timestamp);
        }

        private void handle_switch_to_workspace (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            var timestamp = event != null ? event.get_time () : Meta.CURRENT_TIME;
            unowned var name = binding.get_name ();

            if (name == "switch-to-workspace-left" || name == "switch-to-workspace-right") {
                var direction = (name == "switch-to-workspace-left" ? Meta.MotionDirection.LEFT : Meta.MotionDirection.RIGHT);
                switch_to_next_workspace (direction, timestamp);
            } else {
                unowned var workspace_manager = get_display ().get_workspace_manager ();

                var workspace_number = int.parse (name.offset ("switch-to-workspace-".length)) - 1;
                var workspace_index = workspace_number.clamp (0, workspace_manager.n_workspaces - 1);

                var workspace = workspace_manager.get_workspace_by_index (workspace_index);
                if (workspace == null) {
                    return;
                }

                workspace.activate (timestamp);
            }
        }

        private void handle_switch_to_workspace_end (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            unowned Meta.WorkspaceManager manager = display.get_workspace_manager ();
            var index = (binding.get_name () == "switch-to-workspace-first" ? 0 : manager.n_workspaces - 1);
            manager.get_workspace_by_index (index).activate (event != null ? event.get_time () : Meta.CURRENT_TIME);
        }

        private void handle_applications_menu (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            launch_action (ActionKeys.PANEL_MAIN_MENU_ACTION);
        }

        /**
         * {@inheritDoc}
         */
        public void switch_to_next_workspace (Meta.MotionDirection direction, uint32 timestamp) {
            layout_manager.multitasking_view.switch_to_next_workspace (direction);
        }

        /**
         * {@inheritDoc}
         */
        public void move_window (Meta.Window? window, Meta.Workspace workspace, uint32 timestamp) {
            if (window == null) {
                return;
            }

            unowned Meta.Display display = get_display ();
            unowned Meta.WorkspaceManager manager = display.get_workspace_manager ();

            unowned var active = manager.get_active_workspace ();

            // don't allow empty workspaces to be created by moving, if we have dynamic workspaces
            if (Utils.get_n_windows (active) == 1 && workspace.index () == manager.n_workspaces - 1) {
                InternalUtils.bell_notify (display);
                return;
            }

            // don't allow moving into non-existing workspaces
            if (active == workspace) {
                InternalUtils.bell_notify (display);
                return;
            }

            layout_manager.multitasking_view.move_window (window, workspace);
        }

        /**
         * {@inheritDoc}
         */
        public ModalProxy push_modal (Clutter.Actor actor, bool grab) {
            var proxy = new ModalProxy ();

            modal_stack.offer_head (proxy);

            if (grab) {
                proxy.grab = stage.grab (actor);
            }

            on_focus_window_changed ();

            // modal already active
            if (modal_stack.size >= 2) {
                return proxy;
            }

            get_display ().get_compositor ().disable_unredirect ();
            return proxy;
        }

        /**
         * {@inheritDoc}
         */
        public void pop_modal (ModalProxy proxy) {
            if (!modal_stack.remove (proxy)) {
                warning ("Attempted to remove a modal proxy that was not in the stack");
                return;
            }

            if (proxy.grab != null) {
                proxy.grab.dismiss ();
            }

            on_focus_window_changed ();

            if (is_modal ()) {
                return;
            }

            modal_focus_window = null;

            unowned var display = get_display ();
            // When the session ends the compositor goes before the last windows do, and their modal grabs end here
            unowned var compositor = display.get_compositor ();
            if (compositor == null) {
                return;
            }

            compositor.enable_unredirect ();
            display.focus_default_window (display.get_current_time ());
        }

        /**
         * {@inheritDoc}
         */
        public bool is_modal () {
            return !modal_stack.is_empty;
        }

        /**
         * {@inheritDoc}
         */
        public bool modal_proxy_valid (ModalProxy proxy) {
            return (proxy in modal_stack);
        }

        /**
         * Mutter can report a new focus window while it is still handling the X11 event that
         * moved the focus. Changing the focus from there only updates Mutter's own record and
         * leaves the X input focus where it is, so the window (a Wine or Proton game) gets no
         * more keyboard input. Wait until Mutter is done.
         */
        private void queue_focus_window_changed () {
            if (focus_window_changed_id != 0) {
                return;
            }

            focus_window_changed_id = Idle.add_full (Priority.HIGH, () => {
                focus_window_changed_id = 0;
                on_focus_window_changed ();
                return Source.REMOVE;
            });
        }

        private void on_focus_window_changed () {
            unowned var display = get_display ();

            if (!is_modal () || modal_stack.peek_head ().grab != null) {
                return;
            }

            if (display.focus_window != null && is_allowed_in_modal (display.focus_window)) {
                modal_focus_window = display.focus_window;
                return;
            }

            // Give the keyboard back, or a window opening behind the lock screen leaves the password
            // prompt unable to receive anything
            if (modal_focus_window != null && is_allowed_in_modal (modal_focus_window)) {
                modal_focus_window.focus (display.get_current_time ());
            } else if (display.focus_window != null) {
                display.unset_input_focus (display.get_current_time ());
            }
        }

        private bool is_allowed_in_modal (Meta.Window window) {
            return overridden_window_group.has_key (window) &&
                modal_stack.peek_head ().is_window_group_allowed (overridden_window_group[window]);
        }

        private void dim_parent_window (Meta.Window window) {
            if (window.window_type != MODAL_DIALOG) {
                return;
            }

            unowned var transient = window.get_transient_for ();
            if (transient == null || transient == window) {
                warning ("No transient found");
                return;
            }

            // The parent may not have an actor yet (X11 windows still being set up)
            var transient_actor = transient.get_compositor_private () as Meta.WindowActor;
            if (transient_actor == null) {
                return;
            }

            var dim_effect = new DimParentEffect (transient_actor);
            window.unmanaged.connect (() => dim_effect.remove ());
        }

        /**
         * {@inheritDoc}
         */
        public void perform_action (ActionType type) {
            unowned var display = get_display ();
            unowned var current = display.get_focus_window ();

            switch (type) {
                case ActionType.SHOW_MULTITASKING_VIEW:
                    if (filter_action (MULTITASKING_VIEW)) {
                        break;
                    }

                    layout_manager.multitasking_view.toggle ();
                    break;
                case ActionType.MAXIMIZE_CURRENT:
                    if (current == null || current.window_type != Meta.WindowType.NORMAL || !current.can_maximize ())
                        break;

                    if (current.is_maximized ()) {
                        current.unmaximize ();
                    } else {
                        current.maximize ();
                    }
                    break;
                case ActionType.HIDE_CURRENT:
                    if (current != null && current.window_type == Meta.WindowType.NORMAL)
                        current.minimize ();
                    break;
                case ActionType.START_MOVE_CURRENT:
                    warning ("Action START_MOVE_CURRENT is deprecated");
                    break;
                case ActionType.START_RESIZE_CURRENT:
                    warning ("Action START_RESIZE_CURRENT is deprecated");
                    break;
                case ActionType.TOGGLE_ALWAYS_ON_TOP_CURRENT:
                    if (current == null)
                        break;

                    if (current.is_above ())
                        current.unmake_above ();
                    else
                        current.make_above ();
                    break;
                case ActionType.TOGGLE_ALWAYS_ON_VISIBLE_WORKSPACE_CURRENT:
                    if (current == null)
                        break;

                    if (current.on_all_workspaces)
                        current.unstick ();
                    else
                        current.stick ();
                    break;
                case ActionType.SWITCH_TO_WORKSPACE_PREVIOUS:
                    if (filter_action (SWITCH_WORKSPACE)) {
                        break;
                    }

                    switch_to_next_workspace (Meta.MotionDirection.LEFT, Meta.CURRENT_TIME);
                    break;
                case ActionType.SWITCH_TO_WORKSPACE_NEXT:
                    if (filter_action (SWITCH_WORKSPACE)) {
                        break;
                    }

                    switch_to_next_workspace (Meta.MotionDirection.RIGHT, Meta.CURRENT_TIME);
                    break;
                case ActionType.MOVE_CURRENT_WORKSPACE_LEFT:
                    unowned var workspace_manager = get_display ().get_workspace_manager ();
                    unowned var active_workspace = workspace_manager.get_active_workspace ();
                    unowned var target_workspace = active_workspace.get_neighbor (Meta.MotionDirection.LEFT);
                    move_window (current, target_workspace, Meta.CURRENT_TIME);
                    break;
                case ActionType.MOVE_CURRENT_WORKSPACE_RIGHT:
                    unowned var workspace_manager = get_display ().get_workspace_manager ();
                    unowned var active_workspace = workspace_manager.get_active_workspace ();
                    unowned var target_workspace = active_workspace.get_neighbor (Meta.MotionDirection.RIGHT);
                    move_window (current, target_workspace, Meta.CURRENT_TIME);
                    break;
                case ActionType.CLOSE_CURRENT:
                    if (current != null && current.can_close ())
                        current.@delete (Meta.CURRENT_TIME);
                    break;
                case ActionType.OPEN_LAUNCHER:
                    launch_action (ActionKeys.PANEL_MAIN_MENU_ACTION);
                    break;
                case ActionType.WINDOW_OVERVIEW:
                    if (filter_action (WINDOW_OVERVIEW)) {
                        break;
                    }

                    layout_manager.window_overview.toggle ();
                    critical ("Window overview is deprecated");
                    break;
                case ActionType.WINDOW_OVERVIEW_ALL:
                    if (filter_action (WINDOW_OVERVIEW)) {
                        break;
                    }

                    layout_manager.window_overview.toggle ();
                    break;
                case ActionType.SWITCH_TO_WORKSPACE_LAST:
                    if (filter_action (SWITCH_WORKSPACE)) {
                        break;
                    }

                    unowned var manager = display.get_workspace_manager ();
                    unowned var workspace = manager.get_workspace_by_index (manager.get_n_workspaces () - 1);
                    workspace.activate (display.get_current_time ());
                    break;
                case ActionType.SCREENSHOT_CURRENT:
                    if (filter_action (SCREENSHOT_WINDOW)) {
                        break;
                    }

                    screenshot_manager.handle_screenshot_current_window_shortcut.begin (false);
                    break;
                default:
                    warning ("Trying to run unknown action");
                    break;
            }
        }

        public override void show_window_menu (Meta.Window window, Meta.WindowMenuType menu, int x, int y) {
            if (menu != WM) {
                warning ("Unsupported window menu type");
                return;
            }

            if (!Utils.get_window_is_normal (window) || NotificationStack.is_notification (window)) {
                return;
            }

            window_menu_manager.show_window_menu (window, x, y);
        }

        public override void show_tile_preview (Meta.Window window, Mtk.Rectangle tile_rect, int tile_monitor_number) {
            if (tile_preview == null) {
                tile_preview = new Clutter.Actor () {
                    background_color = Drawing.StyleManager.get_instance ().theme_accent_color,
                    opacity = 0
                };

                window_group.add_child (tile_preview);
            } else {
                float width, height, x, y;
                tile_preview.get_position (out x, out y);
                tile_preview.get_size (out width, out height);

                if ((tile_rect.width == width && tile_rect.height == height && tile_rect.x == x && tile_rect.y == y)
                    || tile_preview.get_transition ("size") != null) {
                    return;
                }
            }

            unowned Meta.WindowActor window_actor = window.get_compositor_private () as Meta.WindowActor;
            window_group.set_child_below_sibling (tile_preview, window_actor);

            var duration = Utils.get_animation_duration (AnimationDuration.SNAP / 2U);

            var rect = window.get_frame_rect ();
            tile_preview.set_position (rect.x, rect.y);
            tile_preview.set_size (rect.width, rect.height);
            tile_preview.show ();

            tile_preview.save_easing_state ();
            tile_preview.set_easing_mode (Clutter.AnimationMode.EASE_IN_OUT_QUAD);
            tile_preview.set_easing_duration (duration);
            tile_preview.opacity = 255U;
            tile_preview.set_position (tile_rect.x, tile_rect.y);
            tile_preview.set_size (tile_rect.width, tile_rect.height);
            tile_preview.restore_easing_state ();
        }

        public override void hide_tile_preview () {
            if (tile_preview != null) {
                tile_preview.remove_all_transitions ();
                tile_preview.opacity = 0U;
                tile_preview.hide ();
                tile_preview = null;
            }
        }

        public override void show_window_menu_for_rect (Meta.Window window, Meta.WindowMenuType menu, Mtk.Rectangle rect) {
            show_window_menu (window, menu, rect.x, rect.y);
        }

        /**
         * Tells the wm to place the {@link window} in the given {@link new_group} instead of the default
         * window group as determined by the wm.
         * The wm will also automatically place transient windows of {@link window} in the same group.
         */
        public void override_window_group (Meta.Window window, WindowGroup new_group) {
            overridden_window_group[window] = new_group;
            window.unmanaged.connect ((_window) => overridden_window_group.unset (_window));

            InternalUtils.wait_for_window_actor_visible (window, (actor) => {
                layout_manager.change_window_group (actor, new_group);

                // FIXME: workaround for https://github.com/elementary/dock/issues/537
                actor.set_scale (1.0, 1.0);
                actor.opacity = 255;
            });
        }

        private void check_window_group (Meta.WindowActor actor) {
            unowned var window = actor.get_meta_window ();

            if (overridden_window_group.has_key (window)) {
                /* We are already overridden so make sure to ignore it */
                return;
            }

            /* Check if we're a transient of a window with an overridden group and if so place there */
            window.foreach_ancestor ((ancestor) => {
                if (overridden_window_group.has_key (ancestor)) {
                    override_window_group (window, overridden_window_group[ancestor]);
                    return false;
                }

                return true;
            });

            if (overridden_window_group.has_key (window)) {
                /* We found an ancestor with an overridden group so we are now being placed in the same group */
                return;
            }

            if (SessionSettings.is_greeter ()) {
                /* If we are in the greeter only the lock screen group is visible,
                   so put everything there. This makes sure stuff like initial setup, keyboard layout overview
                   etc. are still visible */
                override_window_group (window, LOCK_SCREEN);
                return;
            }

            if (NotificationStack.is_notification (window)) {
                override_window_group (window, DESKTOP_SHELL);
                notification_stack.show_notification (actor);
            }

            // Workaround for X11 bug: https://github.com/elementary/gala/issues/2071
            if (window.window_type == MENU ||
                window.window_type == DROPDOWN_MENU ||
                window.window_type == POPUP_MENU ||
                window.window_type == TOOLTIP
            ) {
                layout_manager.change_window_group (actor, MENU);
            }
        }

        /*
         * effects
         */

        // must wait for size_changed to get updated frame_rect
        // as which_change is not passed to size_changed, save it as instance variable
        public override void size_change (Meta.WindowActor actor, Meta.SizeChange which_change, Mtk.Rectangle old_frame_rect, Mtk.Rectangle old_buffer_rect) {
            if (actor.meta_window.window_type != NORMAL || !Meta.Prefs.get_gnome_animations () || Utils.should_reduce_motion ()) {
                size_change_completed (actor);
                return;
            }

            var snapshot = Utils.get_window_actor_snapshot (actor, old_frame_rect);

            if (snapshot == null) {
                size_change_completed (actor);
                return;
            }

            var info = new SizeChangeInfo (which_change, old_frame_rect, snapshot);
            pending_size_change[actor] = info;
        }

        // size_changed gets called after frame_rect has updated
        public override void size_changed (Meta.WindowActor actor) {
            SizeChangeInfo info;
            if (!pending_size_change.unset (actor, out info)) {
                return;
            }

            unowned var window = actor.get_meta_window ();
            var new_rect = window.get_frame_rect ();

            var old_rect = info.old_rect;

            switch (info.change) {
                case Meta.SizeChange.MAXIMIZE:
                case Meta.SizeChange.FULLSCREEN:
                    // don't animate resizing of two tiled windows with mouse drag
                    if (window.get_tile_match () != null && !window.maximized_horizontally) {
                        var old_end = old_rect.x + old_rect.width;
                        var new_end = new_rect.x + new_rect.width;

                        // a tiled window is just resized (and not moved) if its start_x or its end_x stays the same
                        if (old_rect.x == new_rect.x || old_end == new_end) {
                            break;
                        }
                    }

                    animate_size_change.begin (actor, old_rect, new_rect, info.snapshot);
                    break;
                case Meta.SizeChange.UNMAXIMIZE:
                case Meta.SizeChange.UNFULLSCREEN:
                    animate_size_change.begin (actor, old_rect, new_rect, info.snapshot);
                    break;
                default:
                    break;
            }

            size_change_completed (actor);
        }

        private async void animate_size_change (Meta.WindowActor actor, Mtk.Rectangle old_rect, Mtk.Rectangle new_rect, Clutter.Actor snapshot) {
            kill_window_effects (actor);

            changing_size.add (actor);

            snapshot.set_position (old_rect.x, old_rect.y);

            ui_group.add_child (snapshot);

            var snapshot_scale_x = (double) new_rect.width / old_rect.width;
            var snapshot_scale_y = (double) new_rect.height / old_rect.height;

            snapshot.save_easing_state ();
            snapshot.set_easing_mode (Clutter.AnimationMode.EASE_IN_OUT_QUAD);
            snapshot.set_easing_duration (AnimationDuration.SNAP);
            snapshot.set_position (new_rect.x, new_rect.y);
            snapshot.set_scale (snapshot_scale_x, snapshot_scale_y);
            snapshot.opacity = 0U;
            snapshot.restore_easing_state ();

            var actor_scale_x = (double) old_rect.width / new_rect.width;
            var actor_scale_y = (double) old_rect.height / new_rect.height;

            /* Since we scale the actor, the difference between the actor origin and where the content actually
               starts (i.e. the difference between buffer rect and frame rect origins) is now scaled too.
               Therefore calculate the position where the content starts (i.e. where the frame rect would be)
               at this size. With the snapshot we don't have this problem because when we take it, we clip it
               to the frame rect so the actor origin is always the content origin there. */

            var new_buffer_rect = actor.meta_window.get_buffer_rect ();

            var scaled_frame_rect_x = new_buffer_rect.x + (new_rect.x - new_buffer_rect.x) * actor_scale_x;
            var scaled_frame_rect_y = new_buffer_rect.y + (new_rect.y - new_buffer_rect.y) * actor_scale_y;

            var translation_x = (float) (old_rect.x - scaled_frame_rect_x);
            var translation_y = (float) (old_rect.y - scaled_frame_rect_y);

            actor.set_pivot_point (0.0f, 0.0f);

            var actor_transition_builder = new TransitionBuilder (actor, AnimationDuration.SNAP, EASE_IN_OUT_QUAD);
            actor_transition_builder.add_property_with_from ("scale-x", actor_scale_x, 1.0, APPLY);
            actor_transition_builder.add_property_with_from ("scale-y", actor_scale_y, 1.0, APPLY);
            actor_transition_builder.add_property_with_from ("translation-x", translation_x, 0.0f, APPLY);
            actor_transition_builder.add_property_with_from ("translation-y", translation_y, 0.0f, APPLY);

            yield actor_transition_builder.run ();

            ui_group.remove_child (snapshot);
            changing_size.remove (actor);
        }

        public override void minimize (Meta.WindowActor actor) {
            animate_minimize.begin (actor);
        }

        private async void animate_minimize (Meta.WindowActor actor) {
            if (actor.get_meta_window ().window_type != NORMAL) {
                minimize_completed (actor);
                return;
            }

            kill_window_effects (actor);
            minimizing.add (actor);

            var builder = new TransitionBuilder (actor, AnimationDuration.HIDE, EASE_IN_EXPO);

            Mtk.Rectangle icon;
            if (get_minimize_target (actor, out icon)) {
                float pivot_x, pivot_y;
                double scale_x, scale_y;
                DockIcons.transform_to_icon (
                    icon, actor.x, actor.y, actor.width, actor.height,
                    out pivot_x, out pivot_y, out scale_x, out scale_y
                );

                actor.set_pivot_point (pivot_x, pivot_y);
                builder.add_property ("scale-x", scale_x, IGNORE);
                builder.add_property ("scale-y", scale_y, IGNORE);
            } else {
                actor.set_pivot_point (0.5f, 1.0f);

                builder.add_property ("scale-x", 0.0, IGNORE);
                builder.add_property ("scale-y", 0.0, IGNORE);
            }

            builder.add_property ("opacity", 0u, RUN);

            yield builder.run ();

            actor.set_pivot_point (0.0f, 0.0f);
            minimizing.remove (actor);
            minimize_completed (actor);
        }

        /** The icon a window is minimized into, if it is known. */
        private bool get_minimize_target (Meta.WindowActor actor, out Mtk.Rectangle icon) {
            unowned var window = actor.get_meta_window ();
            var dock_frame = ShellClientsManager.get_instance ().get_dock_frame ();
            return DockIcons.get_default ().get_target (window.get_id (), dock_frame, window, out icon);
        }

        public override void unminimize (Meta.WindowActor actor) {
            animate_unminimize.begin (actor);
        }

        private async void animate_unminimize (Meta.WindowActor actor) {
            actor.show ();

            if (actor.meta_window.window_type != NORMAL) {
                unminimize_completed (actor);
                return;
            }

            actor.remove_all_transitions ();

            unminimizing.add (actor);

            // Out of the icon it went into, or else up from its bottom edge
            float pivot_x = 0.5f, pivot_y = 1.0f;
            double from_scale_x = 0.01, from_scale_y = 0.1;
            Mtk.Rectangle icon;
            if (get_minimize_target (actor, out icon)) {
                DockIcons.transform_to_icon (
                    icon, actor.x, actor.y, actor.width, actor.height,
                    out pivot_x, out pivot_y, out from_scale_x, out from_scale_y
                );
            }

            actor.set_pivot_point (pivot_x, pivot_y);

            var builder = new TransitionBuilder (actor, AnimationDuration.HIDE, EASE_OUT_EXPO);
            builder.add_property_with_from ("scale-x", from_scale_x, 1.0, APPLY);
            builder.add_property_with_from ("scale-y", from_scale_y, 1.0, APPLY);
            builder.add_property_with_from ("opacity", 0U, 255U, RUN);

            yield builder.run ();

            actor.set_pivot_point (0.0f, 0.0f);
            unminimizing.remove (actor);
            unminimize_completed (actor);
        }

        public override void map (Meta.WindowActor actor) {
            unowned var window = actor.get_meta_window ();

            WindowStateSaver.on_map (window);

            actor.remove_all_transitions ();
            actor.show ();

            // Notifications initial animation is handled by the notification stack
            if (NotificationStack.is_notification (window) || !Meta.Prefs.get_gnome_animations ()) {
                dim_parent_window (window);
                map_completed (actor);
                return;
            }

            animate_map.begin (actor);
        }

        private async void animate_map (Meta.WindowActor actor) {
            var window = actor.meta_window;

            mapping.add (actor);

            switch (window.window_type) {
                case Meta.WindowType.NORMAL:
                    if (window.maximized_vertically || window.maximized_horizontally) {
                        var outer_rect = window.get_frame_rect ();
                        actor.set_position (outer_rect.x, outer_rect.y);
                    }

                    actor.set_pivot_point (0.5f, 1.0f);

                    var builder = new TransitionBuilder (actor, AnimationDuration.HIDE, EASE_OUT_EXPO);
                    builder.add_property_with_from ("scale-x", 0.01, 1.0, APPLY);
                    builder.add_property_with_from ("scale-y", 0.1, 1.0, APPLY);
                    builder.add_property_with_from ("opacity", 0U, 255U, RUN);
                    yield builder.run ();
                    break;

                case Meta.WindowType.MODAL_DIALOG:
                case Meta.WindowType.DIALOG:
                    dim_parent_window (window);
                    actor.set_pivot_point (0.5f, 0.5f);

                    var builder = new TransitionBuilder (actor, 200, EASE_OUT_QUAD);
                    builder.add_property_with_from ("scale-x", 1.05, 1.0, APPLY);
                    builder.add_property_with_from ("scale-y", 1.05, 1.0, APPLY);
                    builder.add_property_with_from ("opacity", 0U, 255U, RUN);
                    yield builder.run ();
                    break;

                default:
                    break;
            }

            mapping.remove (actor);
            map_completed (actor);
        }

        public override void destroy (Meta.WindowActor actor) {
            actor.remove_all_transitions ();

            animate_destroy.begin (actor);
        }

        private async void animate_destroy (Meta.WindowActor actor) {
            var window = actor.meta_window;

            destroying.add (actor);

            switch (window.window_type) {
                case Meta.WindowType.NORMAL:
                    actor.set_pivot_point (0.5f, 0.5f);
                    actor.show ();

                    var builder = new TransitionBuilder (actor, AnimationDuration.CLOSE, LINEAR);
                    builder.add_property ("scale-x", 0.8, IGNORE);
                    builder.add_property ("scale-y", 0.8, IGNORE);
                    builder.add_property ("opacity", 0U, RUN);
                    yield builder.run ();

                    Utils.clear_window_cache (window);
                    break;

                case Meta.WindowType.MODAL_DIALOG:
                case Meta.WindowType.DIALOG:
                    actor.set_pivot_point (0.5f, 0.5f);

                    var builder = new TransitionBuilder (actor, 150, EASE_OUT_QUAD);
                    builder.add_property ("scale-x", 1.05, IGNORE);
                    builder.add_property ("scale-y", 1.05, IGNORE);
                    builder.add_property ("opacity", 0U, RUN);
                    yield builder.run ();
                    break;

                default:
                    if (NotificationStack.is_notification (window)) {
                        yield notification_stack.destroy_notification (actor);
                    }
                    break;
            }

            destroying.remove (actor);
            destroy_completed (actor);
        }

        /**
         * Cancel attached animation of an actor and reset its animation properties.
         */
        private void end_animation (ref Gee.HashSet<Meta.WindowActor> list, Meta.WindowActor actor) {
            if (!list.contains (actor)) {
                return;
            }

            actor.remove_all_transitions ();
            actor.opacity = 255U;
            actor.set_scale (1.0, 1.0);
            // A size change that is cut off would otherwise leave the window drawn away from where it takes input
            actor.set_translation (0.0f, 0.0f, 0.0f);
            actor.rotation_angle_x = 0.0;
            actor.set_pivot_point (0.0f, 0.0f);

            list.remove (actor);
        }

        public override void kill_window_effects (Meta.WindowActor actor) {
            if (pending_size_change.unset (actor)) {
                size_change_completed (actor);
            }

            end_animation (ref unminimizing, actor);
            end_animation (ref minimizing, actor);
            end_animation (ref mapping, actor);
            end_animation (ref destroying, actor);
            end_animation (ref changing_size, actor);
        }

        public override void switch_workspace (int from, int to, Meta.MotionDirection direction) {
            switch_workspace_completed ();
        }

        public override void kill_switch_workspace () {
            layout_manager.multitasking_view.kill_switch_workspace ();
        }

        public override void locate_pointer () {
            layout_manager.pointer_locator.show_ripple ();
        }

        public override bool keybinding_filter (Meta.KeyBinding binding) {
            if (!is_modal ()) {
                return false;
            }

            var action = Meta.Prefs.get_keybinding_action (binding.get_name ());

            switch (action) {
                case Meta.KeyBindingAction.OVERLAY_KEY:
                    if (behavior_settings.get_string ("overlay-action") == OPEN_MULTITASKING_VIEW) {
                        return filter_action (MULTITASKING_VIEW);
                    }

                    return true;
                case Meta.KeyBindingAction.WORKSPACE_1:
                case Meta.KeyBindingAction.WORKSPACE_2:
                case Meta.KeyBindingAction.WORKSPACE_3:
                case Meta.KeyBindingAction.WORKSPACE_4:
                case Meta.KeyBindingAction.WORKSPACE_5:
                case Meta.KeyBindingAction.WORKSPACE_6:
                case Meta.KeyBindingAction.WORKSPACE_7:
                case Meta.KeyBindingAction.WORKSPACE_8:
                case Meta.KeyBindingAction.WORKSPACE_9:
                case Meta.KeyBindingAction.WORKSPACE_10:
                case Meta.KeyBindingAction.WORKSPACE_11:
                case Meta.KeyBindingAction.WORKSPACE_12:
                case Meta.KeyBindingAction.WORKSPACE_LEFT:
                case Meta.KeyBindingAction.WORKSPACE_RIGHT:
                    return filter_action (SWITCH_WORKSPACE);
                case Meta.KeyBindingAction.SWITCH_APPLICATIONS:
                case Meta.KeyBindingAction.SWITCH_APPLICATIONS_BACKWARD:
                case Meta.KeyBindingAction.SWITCH_WINDOWS:
                case Meta.KeyBindingAction.SWITCH_WINDOWS_BACKWARD:
                case Meta.KeyBindingAction.SWITCH_GROUP:
                case Meta.KeyBindingAction.SWITCH_GROUP_BACKWARD:
                    return filter_action (SWITCH_WINDOWS);
                case Meta.KeyBindingAction.LOCATE_POINTER_KEY:
                    return filter_action (LOCATE_POINTER);
                case Meta.KeyBindingAction.NONE:
                    return filter_action (MEDIA_KEYS);
                default:
                    break;
            }

            switch (binding.get_name ()) {
                case "cycle-workspaces-next":
                case "cycle-workspaces-previous":
                case "switch-to-workspace-first":
                case "switch-to-workspace-last":
                case "switch-to-workspace-end":
                    return filter_action (SWITCH_WORKSPACE);
                case "zoom-in":
                case "zoom-out":
                    return filter_action (ZOOM);
                case "toggle-multitasking-view":
                    return filter_action (MULTITASKING_VIEW);
                case "expose-all-windows":
                    return filter_action (WINDOW_OVERVIEW);
                case "screenshot":
                case "screenshot-clip":
                case "interactive-screenshot":
                    return filter_action (SCREENSHOT);
                case "area-screenshot":
                case "area-screenshot-clip":
                    return filter_action (SCREENSHOT_AREA);
                case "window-screenshot":
                case "window-screenshot-clip":
                    return filter_action (SCREENSHOT_WINDOW);
                default:
                    break;
            }

            return false;
        }

        public bool filter_action (ModalActions action) {
            if (!is_modal ()) {
                return false;
            }

            return modal_stack.peek_head ().filter_action (action);
        }

        public override void confirm_display_change () {
            unowned var monitor_manager = get_display ().get_context ().get_backend ().get_monitor_manager ();
            var timeout = monitor_manager.get_display_configuration_timeout ();
            var summary = ngettext (
                "Changes will automatically revert after %i second.",
                "Changes will automatically revert after %i seconds.",
                timeout
            );
            uint dialog_timeout_id = 0;

            var dialog = new AccessDialog (
                _("Keep new display settings?"),
                summary.printf (timeout),
                "preferences-desktop-display"
            ) {
                accept_label = _("Keep Settings"),
                deny_label = _("Use Previous Settings")
            };

            dialog.show.connect (() => {
                dialog_timeout_id = Timeout.add_seconds (timeout, () => {
                    dialog_timeout_id = 0;
                    dialog.close ();

                    return Source.REMOVE;
                });
            });

            dialog.response.connect ((res) => {
                if (dialog_timeout_id != 0) {
                    Source.remove (dialog_timeout_id);
                    dialog_timeout_id = 0;
                }

                complete_display_change (res == 0);
            });

            dialog.show ();
        }

        public override Meta.CloseDialog? create_close_dialog (Meta.Window window) {
            return new CloseDialog (window_tracker.get_app_for_window (window), window);
        }

        public override Meta.InhibitShortcutsDialog create_inhibit_shortcuts_dialog (Meta.Window window) {
            return new InhibitShortcutsDialog (window_tracker.get_app_for_window (window), window);
        }
    }
}
