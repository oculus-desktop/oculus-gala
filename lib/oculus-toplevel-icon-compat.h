/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: libmutter API added by our downstream patch (packages/specs/oculus-mutter).
 * Declared here so gala also compiles against an unpatched mutter-devel; it only runs on the patched libmutter.
 */
#pragma once

#include <glib.h>
#include <meta/window.h>

const char *meta_window_get_toplevel_icon_name (MetaWindow *window);
GBytes *meta_window_get_toplevel_icon_png (MetaWindow *window);
