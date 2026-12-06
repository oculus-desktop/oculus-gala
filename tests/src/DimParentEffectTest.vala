/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Regression test: a modal dialog's unmanaged handler used to call get_effect () on a parent
 * actor that was already freed, crashing Gala when an X11 client closed its windows.
 */
public class Gala.DimParentEffectTest : MutterTestCase {
    construct {
        add_test ("Test effect is added and removed", test_add_remove);
        add_test ("Test remove after actor is gone does not crash", test_remove_after_actor_destroyed);
    }

    private void test_add_remove () {
        var actor = new Clutter.Actor ();
        stage.add_child (actor);

        var effect = new DimParentEffect (actor);
        assert_nonnull (actor.get_effect (DimParentEffect.EFFECT_NAME));

        effect.remove ();
        assert_null (actor.get_effect (DimParentEffect.EFFECT_NAME));

        // Removing twice is harmless
        effect.remove ();

        stage.remove_child (actor);
    }

    private void test_remove_after_actor_destroyed () {
        var actor = new Clutter.Actor ();
        stage.add_child (actor);

        var effect = new DimParentEffect (actor);

        // The parent window is destroyed before the dialog is unmanaged
        stage.remove_child (actor);
        assert_finalize_object (ref actor);

        // Must not touch the freed actor
        effect.remove ();
    }
}
