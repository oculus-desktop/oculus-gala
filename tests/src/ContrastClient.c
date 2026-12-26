/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 *
 * A window that asks the compositor under test whether light or dark text reads better on its header, and prints every
 * answer. Usage: contrast-client WIDTH HEIGHT [ALPHA [popup]]. The glass it says it paints is black, ALPHA solid.
 * With "popup" it asks about a pop-up of the window instead of the window.
 */

#include <gtk/gtk.h>
#include <gdk/wayland/gdkwayland.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "oculus-contrast-v1-client-protocol.h"

static struct oculus_contrast_v1 *manager;
static struct oculus_contrast_region_v1 *region;
static GtkWidget *target;
static int alpha = 128;

static void
on_global (void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version)
{
  if (strcmp (interface, oculus_contrast_v1_interface.name) == 0)
    manager = wl_registry_bind (registry, name, &oculus_contrast_v1_interface, 1);
}

static void
on_global_remove (void *data, struct wl_registry *registry, uint32_t name)
{
}

static const struct wl_registry_listener registry_listener = { on_global, on_global_remove };

static void
on_foreground (void *data, struct oculus_contrast_region_v1 *object, uint32_t foreground)
{
  printf ("%u\n", foreground);
  fflush (stdout);
}

static const struct oculus_contrast_region_v1_listener region_listener = { on_foreground };

/* Asked again and again: the compositor only takes notice once the window is up, and answers when something changes */
static gboolean
ask (gpointer user_data)
{
  GdkSurface *surface = gtk_native_get_surface (GTK_NATIVE (target));

  if (surface == NULL || !gdk_surface_get_mapped (surface))
    return G_SOURCE_CONTINUE;

  if (region == NULL)
    {
      region = oculus_contrast_v1_get_region (manager, gdk_wayland_surface_get_wl_surface (surface));
      oculus_contrast_region_v1_add_listener (region, &region_listener, NULL);
    }

  oculus_contrast_region_v1_set_glass (region, 0, 0, 0, alpha);
  oculus_contrast_region_v1_set_region (region, 0, 0, 0, 48);
  gtk_widget_queue_draw (target);

  return G_SOURCE_CONTINUE;
}

int
main (int argc, char **argv)
{
  GtkWidget *window;
  struct wl_display *display;

  if (argc < 3)
    return 2;

  gtk_init ();

  window = gtk_window_new ();
  gtk_window_set_default_size (GTK_WINDOW (window), atoi (argv[1]), atoi (argv[2]));
  target = window;
  if (argc > 3)
    alpha = atoi (argv[3]);

  display = gdk_wayland_display_get_wl_display (gdk_display_get_default ());
  wl_registry_add_listener (wl_display_get_registry (display), &registry_listener, NULL);
  wl_display_roundtrip (display);
  if (manager == NULL)
    return 1;

  gtk_window_present (GTK_WINDOW (window));

  if (argc > 4)
    {
      GtkWidget *box = gtk_box_new (GTK_ORIENTATION_VERTICAL, 0);
      GtkWidget *popover = gtk_popover_new ();

      gtk_window_set_child (GTK_WINDOW (window), box);
      gtk_widget_set_parent (popover, box);
      gtk_popover_set_autohide (GTK_POPOVER (popover), FALSE);
      gtk_widget_set_size_request (popover, 320, 120);
      gtk_popover_popup (GTK_POPOVER (popover));
      target = popover;
    }

  g_timeout_add (100, ask, NULL);
  while (TRUE)
    g_main_context_iteration (NULL, TRUE);
}
