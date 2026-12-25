/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/gaming).
 */

const string STATE_TYPE = "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssss)a{sv})a{sv})";

// One monitor with a fixed and a variable twin at the same size, plus an unrelated 1080p mode.
string state_text (bool variable_is_current, bool with_variable) {
    var fixed_current = variable_is_current ? "@a{sv} {}" : "{'is-current': <true>}";
    var variable_current = variable_is_current ? "{'refresh-rate-mode': <'variable'>, 'is-current': <true>}" : "{'refresh-rate-mode': <'variable'>}";
    var variable_mode = with_variable ? ", ('2560x1440@144.000-vrr', 2560, 1440, 144.0, 1.0, [1.0], %s)".printf (variable_current) : "";

    return ("(uint32 5, [(('DP-1', 'V', 'P', 'S'), [('2560x1440@144.000', 2560, 1440, 144.0, 1.0, [1.0], %s)%s, " +
            "('1920x1080@60.000', 1920, 1080, 60.0, 1.0, [1.0], @a{sv} {})], {'color-mode': <uint32 1>})], " +
            "[(0, 0, 1.0, uint32 0, true, [('DP-1', 'V', 'P', 'S')], @a{sv} {})], {'layout-mode': <uint32 1>})")
            .printf (fixed_current, variable_mode);
}

Variant parse (string text) {
    try {
        return Variant.parse (new VariantType (STATE_TYPE), text);
    } catch (Error e) {
        error ("bad test data: %s", e.message);
    }
}

string? chosen_mode (Variant request) {
    // (u serial, u method, a(iiduba(ssa{sv})) logical, a{sv} props) -> first logical -> monitors -> first -> mode id
    var logical = request.get_child_value (2).get_child_value (0);
    return logical.get_child_value (5).get_child_value (0).get_child_value (1).get_string ();
}

void test_no_change_when_policy_is_off () {
    assert_null (Gala.VrrPlanner.plan (parse (state_text (false, true)), (c) => false));
}

void test_switches_to_variable_twin () {
    var request = Gala.VrrPlanner.plan (parse (state_text (false, true)), (c) => c == "DP-1");
    assert_nonnull (request);
    assert_cmpuint (request.get_child_value (0).get_uint32 (), CompareOperator.EQ, 5); // serial passed through
    assert_cmpuint (request.get_child_value (1).get_uint32 (), CompareOperator.EQ, 1); // temporary, never persistent
    assert_cmpstr (chosen_mode (request), CompareOperator.EQ, "2560x1440@144.000-vrr");
}

void test_switches_back_to_fixed () {
    var request = Gala.VrrPlanner.plan (parse (state_text (true, true)), (c) => false);
    assert_nonnull (request);
    assert_cmpstr (chosen_mode (request), CompareOperator.EQ, "2560x1440@144.000");
}

void test_already_variable_is_left_alone () {
    assert_null (Gala.VrrPlanner.plan (parse (state_text (true, true)), (c) => true));
}

void test_monitor_without_variable_mode_is_left_alone () {
    assert_null (Gala.VrrPlanner.plan (parse (state_text (false, false)), (c) => true));
}

void test_color_mode_and_layout_mode_are_kept () {
    var request = Gala.VrrPlanner.plan (parse (state_text (false, true)), (c) => true);
    assert_nonnull (request);
    var logical = request.get_child_value (2).get_child_value (0);
    var monitor_props = logical.get_child_value (5).get_child_value (0).get_child_value (2);
    assert_cmpuint (monitor_props.lookup_value ("color-mode", VariantType.UINT32).get_uint32 (), CompareOperator.EQ, 1);
    assert_cmpuint (request.get_child_value (3).lookup_value ("layout-mode", VariantType.UINT32).get_uint32 (), CompareOperator.EQ, 1);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/vrr/off-changes-nothing", test_no_change_when_policy_is_off);
    Test.add_func ("/vrr/switches-to-variable", test_switches_to_variable_twin);
    Test.add_func ("/vrr/switches-back-to-fixed", test_switches_back_to_fixed);
    Test.add_func ("/vrr/already-variable", test_already_variable_is_left_alone);
    Test.add_func ("/vrr/no-variable-mode", test_monitor_without_variable_mode_is_left_alone);
    Test.add_func ("/vrr/keeps-properties", test_color_mode_and_layout_mode_are_kept);
    return Test.run ();
}
