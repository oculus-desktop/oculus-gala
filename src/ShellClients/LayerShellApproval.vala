/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

namespace Gala {
    [CCode (cname = "meta_window_get_sandbox_app_id", cheader_filename = "oculus-mutter-compat.h")]
    private extern unowned string? get_sandbox_app_id (Meta.Window window);

    [CCode (cname = "meta_window_resolve_layer_shell_approval", cheader_filename = "oculus-mutter-compat.h")]
    private extern void resolve_layer_shell_approval (Meta.Window window, bool allow);

    private static void on_layer_shell_approval_requested (Meta.Window window, void* user_data) {
        ((LayerShellApproval) user_data).request (window);
    }
}

/**
 * Mutter holds the layer surface of a sandboxed app that was not granted layer-shell. This asks the user, with the
 * portal dialog of the desktop, and tells mutter the answer. "Remember" is kept in the user's grants, the same
 * desktop file keys mutter reads when the app connects (X-KDE-Wayland-Interfaces, X-Oculus-Wayland-Denied).
 */
public class Gala.LayerShellApproval : Object {
    private const string INTERFACE = "zwlr_layer_shell_v1";
    private const string PROMPT_NAME = "org.freedesktop.impl.portal.desktop.pantheon";
    private const string PROMPT_PATH = "/com/oculusdesktop/LayerShellPrompt";
    private const string PROMPT_INTERFACE = "com.oculusdesktop.LayerShellPrompt";
    private const int TIMEOUT_MS = 120 * 1000; // nobody there: no

    private const uint32 ALLOW_ONCE = 0;
    private const uint32 ALLOW_ALWAYS = 1;
    private const uint32 DENY_ALWAYS = 3;

    // The windows that wait for an answer about an app: one question per app at a time
    private HashTable<string, GenericArray<Meta.Window>> waiting = new HashTable<string, GenericArray<Meta.Window>> (str_hash, str_equal);

    public void watch (Meta.Window window) {
        Signal.connect (window, "layer-shell-approval-requested", (Callback) on_layer_shell_approval_requested, this);
        window.unmanaged.connect (() => SignalHandler.disconnect_by_data (window, (void*) this));
    }

    public void request (Meta.Window window) {
        var app_id = get_sandbox_app_id (window);
        if (app_id == null) {
            resolve_layer_shell_approval (window, true);
            return;
        }

        var list = waiting[app_id];
        if (list != null) {
            list.add (window);
            return;
        }

        list = new GenericArray<Meta.Window> ();
        list.add (window);
        waiting[app_id] = list;
        ask.begin (app_id);
    }

    private async void ask (string app_id) {
        uint32 answer = 2; // deny, this time

        try {
            var connection = yield Bus.get (BusType.SESSION);
            var reply = yield connection.call (
                PROMPT_NAME, PROMPT_PATH, PROMPT_INTERFACE, "Ask",
                new Variant ("(s)", app_id), new VariantType ("(u)"),
                DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, TIMEOUT_MS
            );
            reply.get ("(u)", out answer);
        } catch (Error e) {
            warning ("Could not ask about layer-shell for %s, refusing: %s", app_id, e.message);
        }

        var allow = answer == ALLOW_ONCE || answer == ALLOW_ALWAYS;
        if (answer == ALLOW_ALWAYS || answer == DENY_ALWAYS) {
            remember (app_id, allow);
        }

        var list = waiting[app_id];
        waiting.remove (app_id);
        if (list != null) {
            list.foreach ((window) => resolve_layer_shell_approval (window, allow));
        }
    }

    private static void remember (string app_id, bool allow) {
        if (app_id == "" || app_id.contains ("/") || app_id.has_prefix (".")) {
            return;
        }

        var dir = Path.build_filename (Environment.get_user_config_dir (), "oculus-desktop", "wayland-grants");
        var path = Path.build_filename (dir, app_id + ".desktop");
        var file = new KeyFile ();

        try {
            DirUtils.create_with_parents (dir, 0700);
            try {
                file.load_from_file (path, KeyFileFlags.KEEP_COMMENTS);
            } catch (Error e) {
                // a new file
            }

            set_member (file, "X-KDE-Wayland-Interfaces", allow);
            set_member (file, "X-Oculus-Wayland-Denied", !allow);
            file.save_to_file (path);
        } catch (Error e) {
            warning ("Could not save the layer-shell choice for %s: %s", app_id, e.message);
        }
    }

    /** Adds or removes layer-shell in the list of a key, keeping what else is there. */
    private static void set_member (KeyFile file, string key, bool present) {
        string[] items = {};
        try {
            items = file.get_string_list ("Desktop Entry", key);
        } catch (Error e) {
            // none yet
        }

        string[] result = {};
        foreach (var item in items) {
            if (item != INTERFACE) {
                result += item;
            }
        }

        if (present) {
            result += INTERFACE;
        }

        if (result.length > 0) {
            file.set_string_list ("Desktop Entry", key, result);
        } else {
            try {
                file.remove_key ("Desktop Entry", key);
            } catch (Error e) {
                // nothing to remove
            }
        }
    }
}
