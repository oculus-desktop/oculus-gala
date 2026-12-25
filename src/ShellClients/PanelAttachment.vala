/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: a layer surface of another client that belongs to the top panel.
 */

/**
 * Keeps a surface above the top panel of its monitor, and hides and moves it with the panel. The panel may come
 * after the surface, go away and come back, or be on another monitor after a change, so the link is remade then.
 */
public class Gala.PanelAttachment : Object {
    private const string[] MIRRORED = { "translation-y", "opacity", "visible" };

    public Meta.Window window { get; construct; }

    private unowned Meta.WindowActor? panel_actor = null;
    private GenericArray<Binding> bindings = new GenericArray<Binding> ();
    private ulong restacked_id = 0;

    public PanelAttachment (Meta.Window window) {
        Object (window: window);
    }

    construct {
        restacked_id = window.display.restacked.connect (raise);
    }

    /** Stops following. Call before the window goes. */
    public void release () {
        set_panel (null);

        if (restacked_id != 0) {
            window.display.disconnect (restacked_id);
            restacked_id = 0;
        }
    }

    public void set_panel (Meta.WindowActor? panel) {
        if (panel == panel_actor) {
            return;
        }

        for (uint i = 0; i < bindings.length; i++) {
            bindings[i].unbind ();
        }
        bindings = new GenericArray<Binding> ();
        panel_actor = panel;

        var actor = (Meta.WindowActor?) window.get_compositor_private ();
        if (panel == null || actor == null) {
            return;
        }

        foreach (unowned var property in MIRRORED) {
            bindings.add (panel.bind_property (property, actor, property, SYNC_CREATE));
        }

        raise ();
    }

    private void raise () {
        var actor = (Meta.WindowActor?) window.get_compositor_private ();
        if (panel_actor == null || actor == null) {
            return;
        }

        unowned var parent = actor.get_parent ();
        if (parent != null && parent == panel_actor.get_parent ()) {
            parent.set_child_above_sibling (actor, panel_actor);
        }
    }
}
