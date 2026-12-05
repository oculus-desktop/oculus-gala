/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/gaming): not for elementary upstream.
 * Removal condition: elementary adds a variable refresh rate policy to Gala.
 */

/**
 * Pure planning step of the VRR policy: turns the result of org.gnome.Mutter.DisplayConfig.GetCurrentState
 * into the arguments of ApplyMonitorsConfig, swapping each monitor between its fixed and variable mode.
 * Kept free of Meta so it can be unit tested.
 */
public class Gala.VrrPlanner : Object {
    private struct ModeInfo {
        string id;
        int width;
        int height;
        double refresh;
        bool variable;
        bool current;
    }

    public delegate bool WantsVrr (string connector);

    /** Returns the ApplyMonitorsConfig arguments if any monitor must change mode, otherwise null. */
    public static Variant? plan (Variant state, WantsVrr wants_vrr) {

        var serial = state.get_child_value (0).get_uint32 ();
        var monitors_v = state.get_child_value (1);
        var logical_v = state.get_child_value (2);
        var global_props = state.get_child_value (3);

        var modes_by_connector = new Gee.HashMap<string, Gee.ArrayList<ModeInfo?>> ();
        var props_by_connector = new Gee.HashMap<string, Variant> ();
        for (var i = 0; i < monitors_v.n_children (); i++) {
            var monitor = monitors_v.get_child_value (i);
            var connector = monitor.get_child_value (0).get_child_value (0).get_string ();
            props_by_connector[connector] = monitor.get_child_value (2);

            var list = new Gee.ArrayList<ModeInfo?> ();
            var modes = monitor.get_child_value (1);
            for (var j = 0; j < modes.n_children (); j++) {
                var mode = modes.get_child_value (j);
                var mode_props = mode.get_child_value (6);
                var info = ModeInfo () {
                    id = mode.get_child_value (0).get_string (),
                    width = mode.get_child_value (1).get_int32 (),
                    height = mode.get_child_value (2).get_int32 (),
                    refresh = mode.get_child_value (3).get_double (),
                    variable = lookup_string (mode_props, "refresh-rate-mode") == "variable",
                    current = lookup_bool (mode_props, "is-current")
                };
                list.add (info);
            }
            modes_by_connector[connector] = list;
        }

        var changed = false;
        var logical_builder = new VariantBuilder (new VariantType ("a(iiduba(ssa{sv}))"));
        for (var i = 0; i < logical_v.n_children (); i++) {
            var logical = logical_v.get_child_value (i);
            var monitors_builder = new VariantBuilder (new VariantType ("a(ssa{sv})"));

            var members = logical.get_child_value (5);
            for (var j = 0; j < members.n_children (); j++) {
                var connector = members.get_child_value (j).get_child_value (0).get_string ();
                var modes = modes_by_connector[connector];
                string? mode_id = null;
                ModeInfo? current = null;
                if (modes != null) {
                    foreach (var m in modes) {
                        if (m.current) {
                            current = m;
                            mode_id = m.id;
                        }
                    }
                }

                if (current == null || mode_id == null) {
                    return null; // unexpected layout: do nothing rather than risk a bad config
                }

                var want = wants_vrr (connector);
                if (current.variable != want) {
                    var twin = find_twin (modes, current, want);
                    if (twin != null) {
                        mode_id = twin.id;
                        changed = true;
                    }
                }

                var prop_builder = new VariantBuilder (new VariantType ("a{sv}"));
                var mprops = props_by_connector[connector];
                if (mprops != null) {
                    if (lookup_bool (mprops, "is-underscanning")) {
                        prop_builder.add ("{sv}", "underscanning", new Variant.boolean (true));
                    }
                    var color_mode = mprops.lookup_value ("color-mode", VariantType.UINT32);
                    if (color_mode != null) {
                        prop_builder.add ("{sv}", "color-mode", color_mode);
                    }
                }
                monitors_builder.add ("(ssa{sv})", connector, mode_id, prop_builder);
            }

            logical_builder.add (
                "(iiduba(ssa{sv}))",
                logical.get_child_value (0).get_int32 (),
                logical.get_child_value (1).get_int32 (),
                logical.get_child_value (2).get_double (),
                logical.get_child_value (3).get_uint32 (),
                logical.get_child_value (4).get_boolean (),
                monitors_builder
            );
        }

        if (!changed) {
            return null;
        }

        var global_builder = new VariantBuilder (new VariantType ("a{sv}"));
        var layout_mode = global_props.lookup_value ("layout-mode", VariantType.UINT32);
        if (layout_mode != null) {
            global_builder.add ("{sv}", "layout-mode", layout_mode);
        }

        // method 1 = temporary: the policy is re-applied each session, nothing is written to monitors.xml
        return new Variant ("(uu@a(iiduba(ssa{sv}))@a{sv})", serial, 1u, logical_builder.end (), global_builder.end ());
    }

    /** The mode of the wanted kind with the same size and the closest refresh rate. */
    private static ModeInfo? find_twin (Gee.ArrayList<ModeInfo?> modes, ModeInfo current, bool want_variable) {
        ModeInfo? best = null;
        foreach (var m in modes) {
            if (m.variable != want_variable || m.width != current.width || m.height != current.height) {
                continue;
            }

            if (best == null || (m.refresh - current.refresh).abs () < (best.refresh - current.refresh).abs ()) {
                best = m;
            }
        }
        return best;
    }

    private static string? lookup_string (Variant dict, string key) {
        var v = dict.lookup_value (key, VariantType.STRING);
        return v != null ? v.get_string () : null;
    }

    private static bool lookup_bool (Variant dict, string key) {
        var v = dict.lookup_value (key, VariantType.BOOLEAN);
        return v != null && v.get_boolean ();
    }
}
