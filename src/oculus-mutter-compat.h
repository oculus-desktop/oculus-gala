/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: libmutter API added by our downstream patch (packages/specs/mutter).
 * Declared here so gala also compiles against an unpatched mutter-devel; it only runs on the patched libmutter.
 */
#pragma once

#include <glib-object.h>
#include <meta/window.h>
#include <meta/meta-wayland-surface.h>

/* Minimizes a window that did not offer the minimize function (Wine games) */
void meta_window_minimize_forced (MetaWindow *window);

void meta_window_set_server_frame_inset (MetaWindow *window, int left, int right, int top, int bottom);

/* wp-content-type-v1 hint: 0 none, 1 photo, 2 video, 3 game */
guint meta_window_get_content_type (MetaWindow *window);

/* wlr-layer-shell state of a window; FALSE for windows that are not layer surfaces */
gboolean meta_window_get_layer_shell_info (MetaWindow *window,
                                           guint      *layer,
                                           guint      *anchor,
                                           int        *exclusive_zone,
                                           guint      *exclusive_edge,
                                           guint      *keyboard_interactivity);

/* Sandboxed apps (wp-security-context-v1) have to be allowed to use layer-shell */
const char *meta_window_get_sandbox_app_id (MetaWindow *window);
void meta_window_resolve_layer_shell_approval (MetaWindow *window,
                                               gboolean    allow);

/* Takes a plain GObject so the Vala side does not need the Meta.WaylandSurface type */
static inline MetaWindow *
oculus_wayland_surface_get_window (GObject *surface)
{
  return meta_wayland_surface_get_window (META_WAYLAND_SURFACE (surface));
}
