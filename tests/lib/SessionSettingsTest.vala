/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** The kind of session is read once per process, so each kind is checked in a process of its own. */
public class Gala.SessionSettingsTest : TestCase {
    construct {
        add_test ("desktop", test_desktop);
        add_test ("greeter", test_greeter);
        add_test ("installer", test_installer);
        add_test ("unknown-kind-is-a-desktop", test_unknown);
    }

    /** Runs the current test again in a new process with `type` as the session type; false in that process. */
    private bool in_parent (string? type) {
        if (Test.subprocess ()) {
            return false;
        }

        if (type == null) {
            Environment.unset_variable ("GALA_SESSION_TYPE");
        } else {
            Environment.set_variable ("GALA_SESSION_TYPE", type, true);
        }

        Test.trap_subprocess (null, 0, 0);
        return true;
    }

    private void check (bool greeter, string clients) {
        assert_true (SessionSettings.is_greeter () == greeter);
        assert_cmpstr (SessionSettings.get_shell_clients_type (), CompareOperator.EQ, clients);
    }

    private void test_desktop () {
        if (in_parent (null)) {
            Test.trap_assert_passed ();
            return;
        }

        check (false, "desktop");
    }

    private void test_greeter () {
        if (in_parent ("greeter")) {
            Test.trap_assert_passed ();
            return;
        }

        check (true, "greeter");
    }

    private void test_installer () {
        if (in_parent ("installer")) {
            Test.trap_assert_passed ();
            return;
        }

        check (true, "installer");
    }

    private void test_unknown () {
        if (in_parent ("kiosk")) {
            // The warning is fatal in a test process, so it is what ends it
            Test.trap_assert_failed ();
            Test.trap_assert_stderr ("*Unknown session type: kiosk*");
            return;
        }

        SessionSettings.is_greeter ();
    }
}
