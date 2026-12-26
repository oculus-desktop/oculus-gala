/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Window and workspace actions of the shell, driven by its keybindings and actions. */
public class Gala.ShellWindowManagerTest : ShellTestCase {
    construct {
        add_test ("maximize-hide-close-actions", test_window_actions);
        add_test ("keep-above-and-sticky-actions", test_above_and_stick);
        add_test ("workspaces-by-keyboard", test_workspace_keys);
        add_test ("move-windows-between-workspaces", test_move_windows);
        add_test ("minimize-all-and-back", test_minimize_all);
        add_test ("minimize-into-the-dock-icon", test_minimize_to_dock);
        add_test ("launch-actions", test_launch_actions);
        add_test ("tile-preview", test_tile_preview);
        add_test ("modal-proxy", test_modal);
        add_test ("fullscreen-and-unfullscreen", test_fullscreen);
        add_test ("window-menu", test_window_menu);
        // Last: it clears the shortcuts that the shell was started with
        add_test ("saved-end-shortcuts-are-carried-over", test_carry_over);
    }

    public override void set_up () {
        // Saved under the old names before the shell starts, which carries them over
        var saved = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        saved.set_strv ("switch-to-workspace-last", { "<Super>F7" });
        saved.set_strv ("move-to-workspace-last", { "<Control><Alt>m" });

        base.set_up ();
        wait_for_name ("com.oculusdesktop.gala");

        var bindings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        bindings.set_strv ("switch-to-workspace-first", { "<Super>Home" });
        bindings.set_strv ("move-to-workspace-first", { "<Control><Alt>j" });
        bindings.set_strv ("cycle-workspaces-next", { "<Super>Page_Down" });
        bindings.set_strv ("cycle-workspaces-previous", { "<Super>Page_Up" });
        bindings.set_strv ("minimize-all", { "<Super>d" });
        bindings.set_strv ("terminal", { "<Super>t" });
        bindings.set_strv ("ai-agent", { "<Super><Shift>a" });
        bindings.set_strv ("panel-main-menu", { "<Super>F9" });

        var mutter = new GLib.Settings ("org.gnome.desktop.wm.keybindings");
        // The "last" actions are also mutter's own
        mutter.set_strv ("switch-to-workspace-last", { "<Super>End" });
        mutter.set_strv ("move-to-workspace-last", { "<Control><Alt>k" });
        mutter.set_strv ("switch-to-workspace-left", { "<Control><Alt>Left" });
        mutter.set_strv ("switch-to-workspace-right", { "<Control><Alt>Right" });
        mutter.set_strv ("move-to-workspace-left", { "<Control><Shift><Alt>Left" });
        mutter.set_strv ("move-to-workspace-right", { "<Control><Shift><Alt>Right" });
        mutter.set_strv ("switch-to-workspace-1", { "<Super>1" });
        mutter.set_strv ("switch-to-workspace-2", { "<Super>2" });
        mutter.set_strv ("move-to-workspace-1", { "<Super><Shift>F1" });
        sleep (100);
    }

    private void perform (ActionType action) {
        string? error_message;
        call ("com.oculusdesktop.gala", "/com/oculusdesktop/gala", "com.oculusdesktop.gala.PerformAction",
            new Variant ("(i)", (int) action), out error_message);
        assert_null (error_message);
        settle ();
    }

    private void test_window_actions () {
        var window = shown_window ();
        assert_false (window.is_maximized ());

        perform (MAXIMIZE_CURRENT);
        assert_true (window.is_maximized ());
        assert_cmpint (window.get_frame_rect ().width, CompareOperator.EQ, 1280);
        perform (MAXIMIZE_CURRENT);
        assert_false (window.is_maximized ());

        perform (HIDE_CURRENT);
        assert_true (window.minimized);
        window.unminimize ();
        window.activate (display.get_current_time ());
        settle ();
        var actor = (Meta.WindowActor) window.get_compositor_private ();
        assert_false (window.minimized);
        assert_true (actor.opacity == 255);

        perform (CLOSE_CURRENT);
        wait_for (() => display.list_all_windows ().length () == 0);
    }

    private void test_above_and_stick () {
        var window = shown_window ();

        perform (TOGGLE_ALWAYS_ON_TOP_CURRENT);
        assert_true (window.is_above ());
        perform (TOGGLE_ALWAYS_ON_TOP_CURRENT);
        assert_false (window.is_above ());

        perform (TOGGLE_ALWAYS_ON_VISIBLE_WORKSPACE_CURRENT);
        assert_true (window.on_all_workspaces);
        perform (TOGGLE_ALWAYS_ON_VISIBLE_WORKSPACE_CURRENT);
        assert_false (window.on_all_workspaces);
    }

    private void test_workspace_keys () {
        shown_window ();
        // Workspaces are dynamic: there is always one empty one after those in use
        wait_for (() => workspaces.n_workspaces == 2);
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);

        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.Right });
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.Left });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        press ({ Clutter.Key.Super_L, Clutter.Key.@2 });
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        press ({ Clutter.Key.Super_L, Clutter.Key.@1 });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        press ({ Clutter.Key.Super_L, Clutter.Key.End });
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        press ({ Clutter.Key.Super_L, Clutter.Key.Home });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        // Gala's own, with the shortcut saved under its old name
        press ({ Clutter.Key.Super_L, Clutter.Key.F7 });
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        press ({ Clutter.Key.Super_L, Clutter.Key.Home });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);

        // Cycling stays on the workspaces that have windows
        press ({ Clutter.Key.Super_L, Clutter.Key.Page_Down });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);

        perform (SWITCH_TO_WORKSPACE_NEXT);
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        perform (SWITCH_TO_WORKSPACE_PREVIOUS);
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        perform (SWITCH_TO_WORKSPACE_LAST);
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
    }

    private void test_carry_over () {
        var settings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        foreach (unowned var key in new string[] { "switch-to-workspace", "move-to-workspace" }) {
            settings.reset (key + "-end");
            settings.reset (key + "-last");
        }

        // Nothing saved, nothing written
        WindowManagerGala.carry_over_workspace_end_keybindings (settings);
        assert_null (settings.get_user_value ("switch-to-workspace-end"));
        assert_null (settings.get_user_value ("move-to-workspace-end"));

        settings.set_strv ("switch-to-workspace-last", { "<Super>F8" });
        settings.set_strv ("move-to-workspace-last", {});
        WindowManagerGala.carry_over_workspace_end_keybindings (settings);
        assert_cmpstr (settings.get_strv ("switch-to-workspace-end")[0], CompareOperator.EQ, "<Super>F8");
        // Turned off stays turned off
        assert_cmpint (settings.get_strv ("move-to-workspace-end").length, CompareOperator.EQ, 0);
        assert_null (settings.get_user_value ("switch-to-workspace-last"));
        assert_null (settings.get_user_value ("move-to-workspace-last"));

        // Only once: going back to the default later does not bring the old one back
        settings.reset ("switch-to-workspace-end");
        WindowManagerGala.carry_over_workspace_end_keybindings (settings);
        assert_null (settings.get_user_value ("switch-to-workspace-end"));

        // A shortcut chosen under the new name is not overwritten
        settings.set_strv ("switch-to-workspace-end", { "<Super>F9" });
        settings.set_strv ("switch-to-workspace-last", { "<Super>F8" });
        WindowManagerGala.carry_over_workspace_end_keybindings (settings);
        assert_cmpstr (settings.get_strv ("switch-to-workspace-end")[0], CompareOperator.EQ, "<Super>F9");
        assert_null (settings.get_user_value ("switch-to-workspace-last"));
    }

    private void test_move_windows () {
        var first = shown_window ();
        var second = shown_window (300, 200);

        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.Shift_L, Clutter.Key.Right });
        assert_cmpint (second.get_workspace ().index (), CompareOperator.EQ, 1);
        assert_cmpint (first.get_workspace ().index (), CompareOperator.EQ, 0);
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);

        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.Shift_L, Clutter.Key.Left });
        assert_cmpint (second.get_workspace ().index (), CompareOperator.EQ, 0);
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);

        perform (MOVE_CURRENT_WORKSPACE_RIGHT);
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);
        perform (MOVE_CURRENT_WORKSPACE_LEFT);
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);

        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.k });
        assert_true (second.get_workspace () != first.get_workspace ());
        second.activate (display.get_current_time ());
        settle ();
        assert_true (workspaces.get_active_workspace () == second.get_workspace ());
        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.j });
        assert_cmpint (second.get_workspace ().index (), CompareOperator.EQ, 0);
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);

        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.m });
        assert_true (second.get_workspace () != first.get_workspace ());
    }

    private void test_minimize_all () {
        var first = shown_window ();
        var second = shown_window (300, 200);

        press ({ Clutter.Key.Super_L, Clutter.Key.d });
        assert_true (first.minimized);
        assert_true (second.minimized);

        press ({ Clutter.Key.Super_L, Clutter.Key.d });
        assert_false (first.minimized);
        assert_false (second.minimized);
        // The window that was on top has the focus again
        assert_true (display.focus_window == second);

        press ({ Clutter.Key.Super_L, Clutter.Key.d });
        // One brought back by hand ends the hide-all: the next press hides again
        first.unminimize ();
        settle ();
        press ({ Clutter.Key.Super_L, Clutter.Key.d });
        assert_true (first.minimized);
        assert_true (second.minimized);
    }

    private void send_icons (string geometries) {
        string? error_message;
        call ("com.oculusdesktop.gala.DesktopIntegration", "/com/oculusdesktop/gala/DesktopIntegration",
            "com.oculusdesktop.gala.DesktopIntegration.SetIconGeometries",
            new Variant.tuple ({ Variant.parse (new VariantType ("a(tiiii)"), geometries) }), out error_message);
        assert_null (error_message);
    }

    /* The actor in the middle of minimizing or coming back, which the pivot shows where it is heading */
    private void assert_heading_for (Meta.WindowActor actor, int x, int y) {
        float pivot_x, pivot_y;
        actor.get_pivot_point (out pivot_x, out pivot_y);
        var scale_x = 48.0 / actor.width;
        var scale_y = 48.0 / actor.height;
        assert_cmpfloat_with_epsilon (actor.x + pivot_x * actor.width * (1 - scale_x), x, 1);
        assert_cmpfloat_with_epsilon (actor.y + pivot_y * actor.height * (1 - scale_y), y, 1);
    }

    private void test_minimize_to_dock () {
        wait_for_name ("com.oculusdesktop.gala.DesktopIntegration");
        // A window stands in for the Dock: the panel at the bottom
        var dock = shown_window (600, 80);
        ShellClientsManager.get_instance ().set_anchor (dock, BOTTOM);
        settle ();
        var frame = ShellClientsManager.get_instance ().get_dock_frame ();
        assert_true (frame != null);

        var window = shown_window ();
        var actor = (Meta.WindowActor) window.get_compositor_private ();

        // Without a position, the window shrinks to its own bottom edge
        window.minimize ();
        sleep (20);
        float pivot_x, pivot_y;
        actor.get_pivot_point (out pivot_x, out pivot_y);
        assert_cmpfloat (pivot_x, CompareOperator.EQ, 0.5f);
        assert_cmpfloat (pivot_y, CompareOperator.EQ, 1.0f);
        settle ();
        window.unminimize ();
        settle ();

        send_icons ("[(uint64 %llu, 40, 10, 48, 48)]".printf (window.get_id ()));

        window.minimize ();
        sleep (20);
        assert_heading_for (actor, frame.x + 40, frame.y + 10);
        settle ();
        assert_true (window.minimized);

        window.unminimize ();
        sleep (20);
        assert_heading_for (actor, frame.x + 40, frame.y + 10);
        wait_for_resting (window);
        actor.get_pivot_point (out pivot_x, out pivot_y);
        assert_cmpfloat (pivot_x, CompareOperator.EQ, 0.0f);

        // Hiding all windows goes the same way
        press ({ Clutter.Key.Super_L, Clutter.Key.d });
        assert_true (window.minimized);
        press ({ Clutter.Key.Super_L, Clutter.Key.d });
        wait_for_resting (window);
    }

    private void test_launch_actions () {
        var behavior = new GLib.Settings ("io.elementary.desktop.wm.behavior");
        fake_program ("run-terminal");
        behavior.set_string ("terminal-action", "run-terminal --new");
        behavior.set_string ("panel-main-menu-action", "com.oculusdesktop.wingpanel --toggle-indicator=app-launcher");

        press ({ Clutter.Key.Super_L, Clutter.Key.t });
        wait_for (() => program_log ("run-terminal") == "--new\n");

        press ({ Clutter.Key.Super_L, Clutter.Key.F9 });
        wait_for (() => "--toggle-indicator=app-launcher" in program_log ("com.oculusdesktop.wingpanel"));

        // Without the agent's desktop file the shortcut only says so
        allow_warning ("coding agent launcher is not installed");
        press ({ Clutter.Key.Super_L, Clutter.Key.Shift_L, Clutter.Key.a });

        // And without a terminal, the default terminal key
        allow_warning ("No terminal is installed");
        behavior.reset ("terminal-action");
        if (new DesktopAppInfo ("com.oculusdesktop.terminal.desktop") == null
            && Intents.get_default_for_intent ("org.freedesktop.Terminal1", null) == null) {
            press ({ Clutter.Key.Super_L, Clutter.Key.t });
        }

        assert_cmpstr (program_log ("run-terminal"), CompareOperator.EQ, "--new\n");
    }

    private void test_tile_preview () {
        var window = shown_window ();
        var before = wm.window_group.get_n_children ();

        Mtk.Rectangle left = { 0, 0, 640, 720 };
        wm.show_tile_preview (window, left, 0);
        settle ();
        assert_cmpint (wm.window_group.get_n_children (), CompareOperator.EQ, before + 1);
        var preview = preview_actor (window);
        assert_cmpfloat (preview.width, CompareOperator.EQ, 640);
        assert_true (preview.opacity == 255);

        Mtk.Rectangle right = { 640, 0, 640, 720 };
        wm.show_tile_preview (window, right, 0);
        settle ();
        assert_cmpfloat (preview_actor (window).x, CompareOperator.EQ, 640);

        wm.hide_tile_preview ();
        assert_cmpint (wm.window_group.get_n_children (), CompareOperator.EQ, before + 1);
        assert_false (preview_actor (window).visible);
    }

    /** The preview sits right below the window it is for. */
    private unowned Clutter.Actor preview_actor (Meta.Window window) {
        unowned var actor = (Meta.WindowActor) window.get_compositor_private ();
        return actor.get_previous_sibling ();
    }

    private void test_modal () {
        shown_window ();
        assert_false (wm.is_modal ());
        assert_false (wm.filter_action (ZOOM));

        var proxy = wm.push_modal (stage, false);
        assert_true (wm.is_modal ());
        assert_true (wm.modal_proxy_valid (proxy));
        proxy.allow_actions (ZOOM);
        assert_false (wm.filter_action (ZOOM));
        assert_true (wm.filter_action (SWITCH_WORKSPACE));

        // Actions the modal does not allow are refused
        perform (SWITCH_TO_WORKSPACE_NEXT);
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        press ({ Clutter.Key.Control_L, Clutter.Key.Alt_L, Clutter.Key.Right });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        press ({ Clutter.Key.Super_L, Clutter.Key.End });
        assert_cmpint (active_workspace, CompareOperator.EQ, 0);
        // The keyboard is taken from the window while the modal holds it
        wait_for (() => display.focus_window == null);

        var grabbing = wm.push_modal (stage, true);
        assert_nonnull (grabbing.grab);
        wm.pop_modal (grabbing);
        wm.pop_modal (proxy);
        assert_false (wm.is_modal ());
        assert_false (wm.modal_proxy_valid (proxy));
        wait_for (() => display.focus_window != null);

        allow_warning ("not in the stack");
        wm.pop_modal (proxy);
    }

    /** Waits until a window is drawn where it is, at its own size. */
    private void wait_for_resting (Meta.Window window) {
        var actor = (Meta.WindowActor) window.get_compositor_private ();
        wait_for (() => {
            double scale_x, scale_y;
            actor.get_scale (out scale_x, out scale_y);
            return scale_x == 1.0 && scale_y == 1.0 && actor.translation_x == 0 && actor.translation_y == 0
                && actor.opacity == 255;
        });
    }

    private void test_fullscreen () {
        var window = shown_window ();

        window.make_fullscreen ();
        wait_for (() => window.get_frame_rect ().width == 1280);
        wait_for_resting (window);

        window.unmake_fullscreen ();
        wait_for (() => window.get_frame_rect ().width == 400);
        wait_for_resting (window);
    }

    private void test_window_menu () {
        var window = shown_window ();
        var service = new FakeDaemon ();
        service.own ();
        sleep (300);

        wm.show_window_menu (window, WM, 30, 40);
        wait_for (() => service.window_menus == 1);
        assert_cmpint (service.x, CompareOperator.EQ, 30);
        assert_cmpint (service.y, CompareOperator.EQ, 40);

        Mtk.Rectangle rect = { 50, 60, 1, 1 };
        wm.show_window_menu_for_rect (window, WM, rect);
        wait_for (() => service.window_menus == 2);
        assert_cmpint (service.x, CompareOperator.EQ, 50);

        allow_warning ("Unsupported window menu type");
        wm.show_window_menu (window, APP, 30, 40);

        // A right click on the desktop asks the daemon for the desktop menu
        window.minimize ();
        settle ();
        click (900, 500, Clutter.Button.SECONDARY);
        wait_for (() => service.desktop_menus == 1);
        service.unown ();
    }
}
