/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

namespace Gala {
    public int main (string[] args) {
        TestRunner.register_test (typeof (ShellStartTest));
        TestRunner.register_test (typeof (ShellEfficiencyTest));
        TestRunner.register_test (typeof (ShellGreeterTest));
        TestRunner.register_test (typeof (ShellServicesTest));
        TestRunner.register_test (typeof (ShellSessionTest));
        TestRunner.register_test (typeof (ShellOverviewTest));
        TestRunner.register_test (typeof (ShellScreenshotTest));
        TestRunner.register_test (typeof (ShellWindowManagerTest));
        var result = TestRunner.run (args);
        ShellTestCase.remove_private_dirs ();
        return result;
    }
}
