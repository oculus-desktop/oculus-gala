/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** What other programs ask of the shell over D-Bus, and its accessibility aids. */
public class Gala.ShellServicesTest : ShellTestCase {
    private const string INTEGRATION = "com.oculusdesktop.gala.DesktopIntegration";

    construct {
        add_test ("applications-and-windows", test_applications);
        add_test ("workspaces", test_workspaces);
        add_test ("quitting-an-application", test_quit);
        add_test ("window-pictures-for-panel-plugins", test_panel_plugins);
        add_test ("window-positions-are-remembered", test_window_state);
        add_test ("grabbed-accelerators", test_accelerators);
        add_test ("colour-filters", test_filters);
        add_test ("zoom", test_zoom);
        add_test ("pointer-aids", test_pointer_aids);
        add_test ("brightness-without-a-backlight", test_brightness);
    }

    public override void set_up () {
        base.set_up ();
        // The test client has no application id: its class is what GTK gives such programs
        fake_app ("test-client.desktop", "Test Client", "test-client-app", "", "StartupWMClass=GTK Application\n");
        wait_for_name (INTEGRATION);
        wait_for_name ("org.gnome.Shell");
        wait_for_name ("com.oculusdesktop.gala.BrightnessManager");
        sleep (300);
    }

    private Variant integration (string method, Variant? parameters = null, out string? error_message = null) {
        return call (INTEGRATION, "/com/oculusdesktop/gala/DesktopIntegration", INTEGRATION + "." + method,
            parameters, out error_message);
    }

    /** The window's entry in GetWindows, or null. */
    private Variant? window_properties (Meta.Window window) {
        var list = integration ("GetWindows").get_child_value (0);
        for (size_t i = 0; i < list.n_children (); i++) {
            var entry = list.get_child_value (i);
            if (entry.get_child_value (0).get_uint64 () == window.get_id ()) {
                return entry.get_child_value (1);
            }
        }

        return null;
    }

    private static string text (Variant properties, string key) {
        return properties.lookup_value (key, VariantType.STRING).get_string ();
    }

    private void test_applications () {
        // Installed after the shell started: give it time to notice
        wait_for (() => AppSystem.get_default ().lookup_app ("test-client.desktop") != null);
        var first = shown_window ();
        var second = shown_window (300, 200);

        var apps = integration ("GetRunningApplications").get_child_value (0);
        assert_cmpuint ((uint) apps.n_children (), CompareOperator.EQ, 1);
        var app_id = apps.get_child_value (0).get_child_value (0).get_string ();
        assert_cmpstr (app_id, CompareOperator.EQ, "test-client.desktop");

        var properties = window_properties (first);
        assert_cmpstr (text (properties, "app-id"), CompareOperator.EQ, app_id);
        assert_cmpstr (text (properties, "title"), CompareOperator.EQ, "gala-test-client");
        assert_false (properties.lookup_value ("has-focus", VariantType.BOOLEAN).get_boolean ());
        assert_cmpint (properties.lookup_value ("workspace-index", VariantType.INT32).get_int32 (), CompareOperator.EQ, 0);
        var frame = first.get_frame_rect ();
        assert_cmpuint (properties.lookup_value ("width", VariantType.UINT32).get_uint32 (), CompareOperator.EQ, frame.width);

        integration ("FocusWindow", new Variant ("(t)", first.get_id ()));
        wait_for (() => display.focus_window == first);

        // Asking again shakes it instead
        unowned var actor = (Clutter.Actor) first.get_compositor_private ();
        integration ("FocusWindow", new Variant ("(t)", first.get_id ()));
        assert_nonnull (actor.get_transition ("notify-already-focused"));
        integration ("FocusWindow", new Variant ("(t)", first.get_id ()));
        wait_for (() => actor.get_transition ("notify-already-focused") == null);

        first.maximize ();
        integration ("FocusWindow", new Variant ("(t)", first.get_id ()));
        assert_null (actor.get_transition ("notify-already-focused"));

        string? error_message;
        integration ("FocusWindow", new Variant ("(t)", (uint64) 12345), out error_message);
        assert_true ("not found" in error_message);

        integration ("MoveWindowToWorkspace", new Variant ("(ti)", second.get_id (), 1));
        wait_for (() => second.get_workspace ().index () == 1);

        integration ("ShowWindowsFor", new Variant ("(s)", app_id));
        unowned var overview = find_actor (typeof (WindowOverview));
        wait_for (() => overview.visible);
        settle ();
        assert_cmpint (find_actors (overview, typeof (WindowClone)).length, CompareOperator.EQ, 2);
        press ({ Clutter.Key.Escape });
        wait_for (() => !overview.visible);

        integration ("ShowWindowsFor", new Variant ("(s)", "missing.desktop"), out error_message);
        assert_true ("App not found" in error_message);

        assert_false (integration ("GetCapsLockState").get_child_value (0).get_boolean ());
        integration ("GetNumLockState", null, out error_message);
        assert_null (error_message);
    }

    private void test_workspaces () {
        var window = shown_window ();
        wait_for (() => workspaces.n_workspaces == 2);
        assert_cmpint (integration ("GetNWorkspaces").get_child_value (0).get_int32 (), CompareOperator.EQ, 2);
        assert_cmpint (integration ("GetActiveWorkspace").get_child_value (0).get_int32 (), CompareOperator.EQ, 0);

        integration ("ActivateWorkspace", new Variant ("(i)", 1));
        wait_for (() => active_workspace == 1);
        integration ("ActivateWorkspace", new Variant ("(i)", 1));
        assert_cmpint (active_workspace, CompareOperator.EQ, 1);

        unowned var workspace = window.get_workspace ();
        integration ("ReorderWorkspace", new Variant ("(ii)", 0, 1));
        wait_for (() => workspace.index () == 1);

        string? error_message;
        integration ("ActivateWorkspace", new Variant ("(i)", 9), out error_message);
        assert_true ("Workspace not found" in error_message);
        integration ("ReorderWorkspace", new Variant ("(ii)", 9, 0), out error_message);
        assert_true ("workspace not found" in error_message);
    }

    private void test_quit () {
        wait_for (() => AppSystem.get_default ().lookup_app ("test-client.desktop") != null);
        shown_window ();
        shown_window (300, 200);

        string? error_message;
        integration ("QuitApp", new Variant ("(s)", "missing.desktop"), out error_message);
        assert_true ("App not found" in error_message);

        integration ("QuitApp", new Variant ("(s)", "test-client.desktop"));
        assert_true (AppQuitter.is_quitting ("test-client.desktop"));
        wait_for (() => display.list_all_windows ().length () == 0);
        wait_for (() => !AppQuitter.is_quitting ("test-client.desktop"));
    }

    private void test_panel_plugins () {
        var window = shown_window (300, 200);
        settle ();
        var picture = new Variant ("(tii)", window.get_id (), 100, 100);
        var close = new Variant ("(t)", window.get_id ());

        string? error_message;
        integration ("GetWindowThumbnail", picture, out error_message);
        assert_true ("Not allowed" in error_message);
        integration ("CloseWindow", close, out error_message);
        assert_true ("Not allowed" in error_message);

        // Only the panel plugins' service is answered, so be it
        uint name_id = 0;
        var acquired = false;
        name_id = Bus.own_name (BusType.SESSION, "com.oculusdesktop.PanelPlugins", BusNameOwnerFlags.NONE, null,
            () => { acquired = true; });
        wait_for (() => acquired);

        var reply = integration ("GetWindowThumbnail", picture, out error_message);
        assert_null (error_message);
        var png = reply.get_child_value (0).get_data_as_bytes ();
        assert_cmpuint (png.get (1), CompareOperator.EQ, 'P');
        assert_cmpuint (png.get (2), CompareOperator.EQ, 'N');
        assert_cmpuint (png.get (3), CompareOperator.EQ, 'G');

        integration ("GetWindowThumbnail", new Variant ("(tii)", window.get_id (), 0, 100), out error_message);
        assert_true ("no picture" in error_message);
        integration ("GetWindowThumbnail", new Variant ("(tii)", (uint64) 12345, 100, 100), out error_message);
        assert_true ("not found" in error_message);

        integration ("CloseWindow", close, out error_message);
        assert_null (error_message);
        wait_for (() => display.list_all_windows ().length () == 0);
        Bus.unown_name (name_id);
    }

    private void test_window_state () {
        wait_for (() => AppSystem.get_default ().lookup_app ("test-client.desktop") != null);
        var window = shown_window ();
        settle ();
        window.move_resize_frame (true, 123, 145, 420, 310);
        wait_for (() => window.get_frame_rect ().x == 123 && window.get_frame_rect ().width == 420);
        settle ();

        window.@delete (display.get_current_time ());
        wait_for (() => display.list_all_windows ().length () == 0);
        settle ();

        // Its next window comes back where it was
        var again = shown_window ();
        wait_for (() => again.get_frame_rect ().x == 123 && again.get_frame_rect ().y == 145);
        assert_cmpint (again.get_frame_rect ().width, CompareOperator.EQ, 420);

        // Suspending saves what is open
        again.move_frame (true, 200, 210);
        settle ();
        emit_system_signal ("/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
            { new Variant.boolean (true) });
        settle ();
        var path = Path.build_filename (private_root, "data", "com.oculusdesktop.gala", "windowstate.db");
        assert_true (FileUtils.test (path, FileTest.EXISTS));
        emit_system_signal ("/org/freedesktop/login1/session/dummy", "org.freedesktop.login1.Session", "Unlock");
    }

    private Variant shell (string method, Variant? parameters = null) {
        string? error_message;
        var reply = call ("org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell." + method, parameters, out error_message);
        assert_null (error_message);
        return reply;
    }

    private uint grab (string accelerator) {
        return shell ("GrabAccelerator", new Variant ("(suu)", accelerator, 1u, (uint) Meta.KeyBindingFlags.TRIGGER_RELEASE)).get_child_value (0).get_uint32 ();
    }

    private void test_accelerators () {
        var activated = new GenericArray<uint> ();
        var released = new GenericArray<uint> ();
        DBusConnection connection = null;
        try {
            connection = Bus.get_sync (BusType.SESSION);
        } catch (Error e) {
            assert_no_error (e);
        }

        connection.signal_subscribe (null, "org.gnome.Shell", "AcceleratorActivated", null, null, DBusSignalFlags.NONE,
            (c, sender, path, iface, name, parameters) => activated.add (parameters.get_child_value (0).get_uint32 ()));
        connection.signal_subscribe (null, "org.gnome.Shell", "AcceleratorDeactivated", null, null, DBusSignalFlags.NONE,
            (c, sender, path, iface, name, parameters) => released.add (parameters.get_child_value (0).get_uint32 ()));

        var action = grab ("<Control><Shift>F9");
        assert_cmpuint (action, CompareOperator.GT, 0);
        // A second program asking for the same keys shares the grab
        assert_cmpuint (grab ("<Control><Shift>F9"), CompareOperator.EQ, action);

        var keys = new uint[] { Clutter.Key.Control_L, Clutter.Key.Shift_L, Clutter.Key.F9 };
        press (keys);
        wait_for (() => activated.length == 1 && released.length == 1);
        assert_cmpuint (activated[0], CompareOperator.EQ, action);
        assert_cmpuint (released[0], CompareOperator.EQ, action);

        // The keys stay grabbed until the last of them lets go
        var parameter = new Variant ("(u)", action);
        assert_true (shell ("UngrabAccelerator", parameter).get_child_value (0).get_boolean ());
        press (keys);
        wait_for (() => activated.length == 2);
        assert_true (shell ("UngrabAccelerator", parameter).get_child_value (0).get_boolean ());
        press (keys);
        settle ();
        assert_cmpint (activated.length, CompareOperator.EQ, 2);
        assert_false (shell ("UngrabAccelerator", parameter).get_child_value (0).get_boolean ());

        var many = new VariantBuilder (new VariantType ("a(suu)"));
        many.add ("(suu)", "<Control><Shift>F10", 1u, 0u);
        many.add ("(suu)", "<Control><Shift>F11", 1u, 0u);
        var actions = shell ("GrabAccelerators", new Variant ("(a(suu))", many)).get_child_value (0);
        assert_cmpuint ((uint) actions.n_children (), CompareOperator.EQ, 2);
        assert_true (shell ("UngrabAccelerators", new Variant ("(@au)", actions)).get_child_value (0).get_boolean ());

        // The volume and brightness bubbles go through the notification server
        var sent = notifications.sent;
        var osd = new VariantBuilder (VariantType.VARDICT);
        osd.add ("{sv}", "monitor", new Variant.int32 (0));
        osd.add ("{sv}", "icon", new Variant.string ("audio-volume-high"));
        osd.add ("{sv}", "label", new Variant.string ("Speakers"));
        osd.add ("{sv}", "level", new Variant.double (0.5));
        shell ("ShowOSD", new Variant ("(a{sv})", osd));
        wait_for (() => notifications.sent == sent + 1);
        assert_cmpstr (notifications.last_summary, CompareOperator.EQ, "Speakers");
    }

    private int effects (Type type) {
        var count = 0;
        foreach (unowned var effect in wm.stage.get_effects ()) {
            if (effect.get_type () == type) {
                count++;
            }
        }

        return count;
    }

    private void test_filters () {
        var settings = new GLib.Settings ("io.elementary.desktop.wm.accessibility");
        var colors = typeof (ColorblindnessCorrectionEffect);
        var monochrome = typeof (MonochromeEffect);
        assert_cmpint (effects (colors) + effects (monochrome), CompareOperator.EQ, 0);

        settings.set_double ("colorblindness-correction-filter-strength", 0.8);
        settings.set_enum ("colorblindness-correction-filter", 1);
        wait_for (() => effects (colors) == 1);
        sleep (700);

        settings.set_double ("colorblindness-correction-filter-strength", 0.4);
        sleep (700);
        assert_cmpint (effects (colors), CompareOperator.EQ, 1);

        // Another kind fades in as the old one fades out
        settings.set_enum ("colorblindness-correction-filter", 2);
        sleep (900);
        assert_cmpint (effects (colors), CompareOperator.EQ, 1);
        settings.set_enum ("colorblindness-correction-filter", 0);
        wait_for (() => effects (colors) == 0);

        // Moving the slider while the filter is off does nothing
        settings.set_double ("monochrome-filter-strength", 0.7);
        sleep (100);
        assert_cmpint (effects (monochrome), CompareOperator.EQ, 0);

        // Turned on at no strength, it appears once there is some
        settings.set_double ("monochrome-filter-strength", 0.0);
        settings.set_boolean ("enable-monochrome-filter", true);
        sleep (100);
        assert_cmpint (effects (monochrome), CompareOperator.EQ, 0);
        settings.set_double ("monochrome-filter-strength", 1.0);
        wait_for (() => effects (monochrome) == 1);
        sleep (700);
        settings.set_boolean ("enable-monochrome-filter", false);
        wait_for (() => effects (monochrome) == 0);

        settings.set_double ("monochrome-filter-strength", 1.0);
        settings.set_boolean ("enable-monochrome-filter", true);
        wait_for (() => effects (monochrome) == 1);
        sleep (700);
        settings.set_double ("monochrome-filter-strength", 0.5);
        sleep (700);
        assert_cmpint (effects (monochrome), CompareOperator.EQ, 1);
        settings.set_boolean ("enable-monochrome-filter", false);
        wait_for (() => effects (monochrome) == 0);
    }

    private void test_zoom () {
        var bindings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");
        bindings.set_strv ("zoom-in", { "<Control><Shift>F5" });
        bindings.set_strv ("zoom-out", { "<Control><Shift>F6" });
        sleep (100);
        move_pointer (640, 360);

        unowned var group = wm.ui_group;
        press ({ Clutter.Key.Control_L, Clutter.Key.Shift_L, Clutter.Key.F5 });
        wait_for (() => group.scale_x == 1.5);
        assert_cmpfloat_with_epsilon (group.pivot_point.x, 0.5f, 0.01f);
        press ({ Clutter.Key.Control_L, Clutter.Key.Shift_L, Clutter.Key.F5 });
        wait_for (() => group.scale_x == 2.0);

        // The view follows the pointer
        move_pointer (320, 180);
        wait_for (() => group.pivot_point.x == 0.25f);

        press ({ Clutter.Key.Control_L, Clutter.Key.Shift_L, Clutter.Key.F6 });
        wait_for (() => group.scale_x == 1.5);
        press ({ Clutter.Key.Control_L, Clutter.Key.Shift_L, Clutter.Key.F6 });
        wait_for (() => group.scale_x == 1.0);
        press ({ Clutter.Key.Control_L, Clutter.Key.Shift_L, Clutter.Key.F6 });
        settle ();
        assert_true (group.scale_x == 1.0);

        // Super and the wheel do the same, when chosen
        new GLib.Settings ("io.elementary.desktop.wm.behavior").set_enum ("super-scroll-action", 2);
        key_down (Clutter.Key.Super_L);
        scroll (Clutter.ScrollDirection.DOWN);
        scroll (Clutter.ScrollDirection.UP);
        key_up (Clutter.Key.Super_L);
        settle ();
    }

    private void test_pointer_aids () {
        var settings = new GLib.Settings ("org.gnome.desktop.interface");
        unowned var locator = find_actor (typeof (PointerLocator));
        move_pointer (400, 300);

        wm.locate_pointer ();
        assert_false (locator.visible);

        settings.set_boolean ("locate-pointer", true);
        wm.locate_pointer ();
        wait_for (() => locator.visible);
        assert_cmpfloat_with_epsilon (locator.x + locator.width / 2, 400, 2);
        wm.locate_pointer ();
        wait_for (() => !locator.visible);

        // The ring that fills while the pointer rests, before a dwell click
        unowned var timer = find_actor (typeof (DwellClickTimer));
        var seat = wm.stage.context.get_backend ().get_default_seat ();
        Signal.emit_by_name (seat, "ptr-a11y-timeout-started", (Clutter.PointerA11yTimeoutType) 1, 400u);
        assert_true (timer.visible);
        assert_cmpfloat_with_epsilon (timer.x + timer.width / 2, 400, 2);
        sleep (600);
        Signal.emit_by_name (seat, "ptr-a11y-timeout-stopped", (Clutter.PointerA11yTimeoutType) 1, true);
        assert_false (timer.visible);
    }

    private void test_brightness () {
        const string NAME = "com.oculusdesktop.gala.BrightnessManager";
        string? error_message;
        var reply = call (NAME, "/com/oculusdesktop/gala/BrightnessManager", "org.freedesktop.DBus.Properties.Get",
            new Variant ("(ss)", NAME, "DimmingEnabled"), out error_message);
        assert_null (error_message);
        assert_false (reply.get_child_value (0).get_variant ().get_boolean ());

        call (NAME, "/com/oculusdesktop/gala/BrightnessManager", "org.freedesktop.DBus.Properties.Set",
            new Variant ("(ssv)", NAME, "DimmingEnabled", new Variant.boolean (true)), out error_message);
        assert_null (error_message);
        reply = call (NAME, "/com/oculusdesktop/gala/BrightnessManager", "org.freedesktop.DBus.Properties.Get",
            new Variant ("(ss)", NAME, "DimmingEnabled"), out error_message);
        assert_true (reply.get_child_value (0).get_variant ().get_boolean ());
    }
}
