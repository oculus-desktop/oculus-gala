/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Gala {
    public int main (string[] args) {
        TestRunner.register_test (typeof (BarrierTest));
        TestRunner.register_test (typeof (ContrastTest));
        TestRunner.register_test (typeof (DimParentEffectTest));
        TestRunner.register_test (typeof (DockIconsTest));
        TestRunner.register_test (typeof (HideTrackerTest));
        TestRunner.register_test (typeof (FocusBorderTest));
        TestRunner.register_test (typeof (ServerTitlebarTest));
        TestRunner.register_test (typeof (TitlebarStyleTest));
        TestRunner.register_test (typeof (WindowSpikeTest));
        TestRunner.register_test (typeof (WindowTrackerTest));
        TestRunner.register_test (typeof (TilingManagerTest));
        TestRunner.register_test (typeof (TilingTwoMonitorsTest));
        return TestRunner.run (args);
    }
}
