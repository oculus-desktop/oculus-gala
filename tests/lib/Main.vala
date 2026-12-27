/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Gala {
    public int main (string[] args) {
        TestRunner.register_test (typeof (AppSystemTest));
        TestRunner.register_test (typeof (ColorTest));
        TestRunner.register_test (typeof (ShadowEffectTest));
        TestRunner.register_test (typeof (CustomCoglVapiTest));
        TestRunner.register_test (typeof (GestureControllerTest));
        TestRunner.register_test (typeof (PropertyTargetTest));
        TestRunner.register_test (typeof (SetupTest));
        TestRunner.register_test (typeof (SwipeTriggerTest));
        TestRunner.register_test (typeof (ThemeTest));
        TestRunner.register_test (typeof (TransitionBuilderTest));
        TestRunner.register_test (typeof (BufferSurfaceTest));
        TestRunner.register_test (typeof (GameModeTest));
        TestRunner.register_test (typeof (WineIconTest));
        TestRunner.register_test (typeof (SessionSettingsTest));
        return TestRunner.run (args);
    }
}
