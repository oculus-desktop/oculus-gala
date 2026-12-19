/* XDG Intents from GLib 2.91, which valac's gio-unix binding does not cover yet */
[CCode (cheader_filename = "gio/gdesktopappinfo.h", lower_case_cprefix = "g_desktop_app_info_")]
namespace Intents {
    public GLib.AppInfo? get_default_for_intent (string interface_name, string? scope);
}
