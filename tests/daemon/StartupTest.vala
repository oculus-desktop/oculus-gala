/*
 * Copyright 2026 Oculus Desktop
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

void test_startup_follows_the_color_scheme () {
    Gtk.init ();
    var settings = Gtk.Settings.get_default ();
    var named = 0;
    settings.notify["gtk-theme-name"].connect (() => named++);

    var app = new Gala.Daemon.Application ();
    try {
        app.register ();
    } catch (Error e) {
        error (e.message);
    }

    var at_startup = named;
    assert_cmpint (at_startup, CompareOperator.GT, 0);

    var dark = settings.gtk_interface_color_scheme == Gtk.InterfaceColorScheme.DARK;
    settings.gtk_interface_color_scheme = dark ? Gtk.InterfaceColorScheme.LIGHT : Gtk.InterfaceColorScheme.DARK;
    assert_cmpint (named, CompareOperator.GT, at_startup);
}

public int main (string[] args) {
    Test.init (ref args);
    // There is no IBus or compositor here, and the daemon says so
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR);
    Test.add_func ("/daemon/startup", test_startup_follows_the_color_scheme);
    return Test.run ();
}
