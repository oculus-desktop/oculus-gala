/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop: libmutter API added by our downstream patch (packages/specs/mutter).
 * Declared here so gala also compiles against an unpatched mutter-devel; it only runs on the patched libmutter.
 */
#pragma once

#include <glib-object.h>
#include <meta/window.h>
#include <meta/meta-wayland-surface.h>

void meta_window_set_server_frame_inset (MetaWindow *window, int left, int right, int top, int bottom);

/* Takes a plain GObject so the Vala side does not need the Meta.WaylandSurface type */
static inline MetaWindow *
oculus_wayland_surface_get_window (GObject *surface)
{
  return meta_wayland_surface_get_window (META_WAYLAND_SURFACE (surface));
}
