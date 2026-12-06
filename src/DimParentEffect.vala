/*
 * Copyright 2026 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Dims the actor of a window's parent while a modal dialog is open.
 *
 * Only a weak reference to the actor is kept: the parent window can be destroyed before
 * the dialog is unmanaged (e.g. an X11 client closing all its windows at once), and a plain
 * unowned pointer would then dangle and crash in clutter_actor_get_effect ().
 */
public class Gala.DimParentEffect : Object {
    public const string EFFECT_NAME = "dim-parent";

    private WeakRef actor_ref;

    public DimParentEffect (Clutter.Actor actor) {
        var dark_effect = new Clutter.BrightnessContrastEffect ();
        dark_effect.set_brightness (-0.4f);
        actor.add_effect_with_name (EFFECT_NAME, dark_effect);

        actor_ref = WeakRef (actor);
    }

    /**
     * Removes the effect again. Does nothing if the actor is already gone.
     */
    public void remove () {
        var actor = (Clutter.Actor?) actor_ref.get ();
        if (actor != null && actor.get_effect (EFFECT_NAME) != null) {
            actor.remove_effect_by_name (EFFECT_NAME);
        }
    }
}
