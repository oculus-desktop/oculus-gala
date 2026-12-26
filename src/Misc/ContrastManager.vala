/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: oculus-contrast-v1. Tells a client whether light or dark text reads better on a translucent part of
 * its window.
 *
 * When an effect on a window actor paints, the framebuffer holds everything below the window and nothing of the window
 * itself. That is where the answer is read from, so it takes in other windows as well as the wallpaper, and it is only
 * worked out when that part of the screen is being redrawn anyway.
 *
 * Every app may ask, sandboxed ones too, so what an answer can tell is kept small. The shell picks the part that is read:
 * the top of the window, where a header bar is, across its whole width. A client cannot move it, narrow it or have
 * several, so all it can learn is roughly how bright that one strip is. Pop-ups are not answered, because a client
 * places those itself.
 */

/** One watched region. It is an effect on its window's actor. */
public class Gala.ContrastRegion : Clutter.Effect {
    // Narrower windows are not answered: the average has to be of a lot of screen
    private const int MIN_WIDTH = 240;
    private const int MIN_HEIGHT = 32;
    private const int MAX_HEIGHT = 64;
    private const string LAST_SAMPLE = "oculus-contrast-last-sample";
    private const int SAMPLE_SIZE = 8;
    private const int64 MIN_INTERVAL_US = 250000;
    // The other colour has to be this much better before the text changes, so that it does not flicker
    private const double HYSTERESIS = 1.2;

    // The vapi takes the buffer as a single byte, by value
    [CCode (cname = "cogl_framebuffer_read_pixels", cheader_filename = "cogl/cogl.h", array_length = false)]
    private static extern bool read_pixels (Cogl.Framebuffer framebuffer, int x, int y, int width, int height, Cogl.PixelFormat format, [CCode (array_length = false)] uint8[] pixels);

    private int strip_height = 0;
    private double glass_red = 1.0;
    private double glass_green = 1.0;
    private double glass_blue = 1.0;
    private double glass_alpha = 0.0;

    private Cogl.Texture2D? texture = null;
    private Cogl.Offscreen? offscreen = null;
    private int offscreen_width = 0;
    private int offscreen_height = 0;

    private uint retry_id = 0;
    private int foreground = -1;

    public signal void foreground_changed (int foreground);

    // Only the height is the client's to choose, and only within a header bar's
    public void set_region (int height) {
        strip_height = height.clamp (MIN_HEIGHT, MAX_HEIGHT);
        refresh ();
    }

    public void set_glass (uint red, uint green, uint blue, uint alpha) {
        glass_red = uint.min (red, 255) / 255.0;
        glass_green = uint.min (green, 255) / 255.0;
        glass_blue = uint.min (blue, 255) / 255.0;
        // Never clearer than half: the answer is about the glass, not a way to measure what is behind it
        glass_alpha = alpha.clamp (128, 255) / 255.0;
        refresh ();
    }

    // The interval still applies: a client cannot ask faster by changing what it says
    private void refresh () {
        if (actor != null) {
            actor.queue_redraw ();
        }
    }

    public void dispose_region () {
        if (retry_id != 0) {
            Source.remove (retry_id);
            retry_id = 0;
        }

        if (actor != null) {
            actor.remove_effect (this);
        }
    }

    public override void paint (Clutter.PaintNode node, Clutter.PaintContext paint_context, Clutter.EffectPaintFlags flags) {
        sample (paint_context);

        var actor_node = new Clutter.ActorNode (actor, -1);
        node.add_child (actor_node);
    }

    private void sample (Clutter.PaintContext paint_context) {
        // Off stage, for a screenshot, there is nothing to learn
        var view = paint_context.get_stage_view ();
        if (view == null || strip_height == 0) {
            return;
        }

        unowned var window_actor = (Meta.WindowActor) actor;
        var window = window_actor.meta_window;

        // An app chooses where its pop-ups go, so one could be used to look around the screen
        if (window.window_type != Meta.WindowType.NORMAL
            && window.window_type != Meta.WindowType.DIALOG
            && window.window_type != Meta.WindowType.MODAL_DIALOG) {
            return;
        }

        // The interval is the window's, so that a new object cannot be used to ask sooner
        var now = GLib.get_monotonic_time ();
        int64? last_sample = window.get_data<int64?> (LAST_SAMPLE);
        if (last_sample != null && now - last_sample < MIN_INTERVAL_US) {
            // Look once more when the interval is over, so the last change is not missed
            if (retry_id == 0) {
                retry_id = Timeout.add ((uint) (MIN_INTERVAL_US / 1000), () => {
                    retry_id = 0;
                    if (actor != null) {
                        actor.queue_redraw ();
                    }
                    return Source.REMOVE;
                });
            }
            return;
        }

        var buffer = window.get_buffer_rect ();
        var frame = window.get_frame_rect ();

        // The top of the window as it is seen, without the shadow its buffer has around it
        float x = (frame.x - buffer.x).clamp (0, buffer.width);
        float y = (frame.y - buffer.y).clamp (0, buffer.height);
        float width = frame.width.clamp (0, buffer.width - (int) x);
        float height = strip_height.clamp (0, buffer.height - (int) y);
        if (width < MIN_WIDTH || height < MIN_HEIGHT) {
            return;
        }

        float actor_x, actor_y;
        actor.get_transformed_position (out actor_x, out actor_y);
        Mtk.Rectangle layout = {};
        view.get_layout (ref layout);
        var scale = view.get_scale ();

        Mtk.Rectangle on_stage = { (int) (actor_x + x), (int) (actor_y + y), (int) width, (int) height };
        // Outside what is being redrawn the framebuffer still holds the last frame, this window and all
        if (paint_context.get_redraw_clip ().contains_rectangle (on_stage) != Mtk.RegionOverlap.IN) {
            return;
        }

        var framebuffer = paint_context.get_framebuffer ();
        var source_x = (int) ((on_stage.x - layout.x) * scale);
        var source_y = (int) ((on_stage.y - layout.y) * scale);
        var source_width = (int) (width * scale);
        var source_height = (int) (height * scale);
        if (source_x < 0 || source_y < 0
            || source_x + source_width > framebuffer.get_width ()
            || source_y + source_height > framebuffer.get_height ()) {
            return;
        }

        if (offscreen == null || offscreen_width != source_width || offscreen_height != source_height) {
            unowned var ctx = actor.context.get_backend ().get_cogl_context ();
            texture = new Cogl.Texture2D.with_size (ctx, source_width, source_height);
            offscreen = new Cogl.Offscreen.with_texture (texture);
            offscreen_width = source_width;
            offscreen_height = source_height;
        }

        try {
            framebuffer.blit (offscreen, source_x, source_y, 0, 0, source_width, source_height);
        } catch (Error e) {
            warning ("Cannot read behind a window: %s", e.message);
            return;
        }

        var pixels = new uint8[source_width * source_height * 4];
        if (!read_pixels (offscreen, 0, 0, source_width, source_height, Cogl.PixelFormat.RGBA_8888_PRE, pixels)) {
            return;
        }

        window.set_data<int64?> (LAST_SAMPLE, now);

        // A grid of points is enough for an average, and cheap
        double red = 0, green = 0, blue = 0;
        for (var row = 0; row < SAMPLE_SIZE; row++) {
            for (var column = 0; column < SAMPLE_SIZE; column++) {
                var px = (2 * column + 1) * source_width / (2 * SAMPLE_SIZE);
                var py = (2 * row + 1) * source_height / (2 * SAMPLE_SIZE);
                var offset = (py * source_width + px) * 4;
                red += pixels[offset] / 255.0;
                green += pixels[offset + 1] / 255.0;
                blue += pixels[offset + 2] / 255.0;
            }
        }

        var count = (double) (SAMPLE_SIZE * SAMPLE_SIZE);
        decide (red / count, green / count, blue / count);
    }

    private static double linear (double channel) {
        return channel <= 0.03928 ? channel / 12.92 : Math.pow ((channel + 0.055) / 1.055, 2.4);
    }

    private void decide (double red, double green, double blue) {
        var luminance = 0.2126 * linear (glass_red * glass_alpha + red * (1 - glass_alpha))
            + 0.7152 * linear (glass_green * glass_alpha + green * (1 - glass_alpha))
            + 0.0722 * linear (glass_blue * glass_alpha + blue * (1 - glass_alpha));

        var with_white = 1.05 / (luminance + 0.05);
        var with_black = (luminance + 0.05) / 0.05;

        var wanted = with_white >= with_black ? 0 : 1;
        if (foreground == 0 && with_black < with_white * HYSTERESIS) {
            wanted = 0;
        } else if (foreground == 1 && with_white < with_black * HYSTERESIS) {
            wanted = 1;
        }

        if (wanted != foreground) {
            foreground = wanted;
            // Not from inside a paint: the client's answer to this asks for another one
            var answer = wanted;
            Idle.add (() => {
                foreground_changed (answer);
                return Source.REMOVE;
            });
        }
    }
}

namespace Gala {
    private static Oculus.Contrast.ManagerInterface contrast_interface;
    private static Oculus.Contrast.RegionInterface contrast_region_interface;
    private static Wl.Global contrast_global;

    public void init_contrast (Meta.Context context) {
        unowned Wl.Display? wl_disp = get_display_from_context (context);
        if (wl_disp == null) {
            return;
        }

        contrast_interface = { contrast_destroy, contrast_get_region };
        contrast_region_interface = { contrast_destroy, contrast_set_region, contrast_set_glass };

        contrast_global = Wl.Global.create (wl_disp, ref Oculus.Contrast.ManagerInterface.iface, 1, (client, version, id) => {
            unowned var resource = client.create_resource (ref Oculus.Contrast.ManagerInterface.iface, (int) version, id);
            resource.set_implementation (&contrast_interface, null, (res) => {});
        });
    }

    private static void contrast_destroy (Wl.Client client, Wl.Resource resource) {
        resource.destroy ();
    }

    /** What an oculus_contrast_region_v1 object holds. The window can come after the request and go before it. */
    private class ContrastObject : GLib.Object {
        private GLib.WeakRef wayland_surface;
        private unowned Wl.Resource? resource;
        private ContrastRegion effect = new ContrastRegion ();

        public ContrastObject (GLib.Object wayland_surface, Wl.Resource resource) {
            this.wayland_surface = GLib.WeakRef (wayland_surface);
            this.resource = resource;
            effect.foreground_changed.connect (on_foreground);
        }

        private void on_foreground (int foreground) {
            if (resource != null) {
                Oculus.Contrast.send_foreground (resource, foreground);
            }
        }

        public ContrastRegion? attach () {
            var surface = wayland_surface.get ();
            if (surface == null) {
                return null;
            }

            Meta.Window? window = null;
            surface.get ("window", out window, null);
            if (window == null) {
                return effect;
            }

            var window_actor = window.get_compositor_private () as Meta.WindowActor;
            if (window_actor != null && effect.actor != window_actor) {
                effect.dispose_region ();
                window_actor.add_effect (effect);
            }

            return effect;
        }

        public void detach () {
            resource = null;
            effect.dispose_region ();
        }
    }

    private static void contrast_region_destroyed (Wl.Resource resource) {
        var object = resource.get_user_data<ContrastObject> ();
        object.detach ();
        object.unref ();
    }

    private static void contrast_get_region (Wl.Client client, Wl.Resource resource, uint32 id, Wl.Resource surface_resource) {
        unowned GLib.Object? wayland_surface = surface_resource.get_user_data<GLib.Object> ();
        unowned var region_resource = client.create_resource (ref Oculus.Contrast.RegionInterface.iface, resource.get_version (), id);
        var object = new ContrastObject (wayland_surface, region_resource);
        region_resource.set_implementation (&contrast_region_interface, object.ref (), contrast_region_destroyed);
    }

    private static void contrast_set_region (Wl.Client client, Wl.Resource resource, int x, int y, int width, int height) {
        var region = resource.get_user_data<ContrastObject> ().attach ();
        if (region != null) {
            region.set_region (height);
        }
    }

    private static void contrast_set_glass (Wl.Client client, Wl.Resource resource, uint32 red, uint32 green, uint32 blue, uint32 alpha) {
        var region = resource.get_user_data<ContrastObject> ().attach ();
        if (region != null) {
            region.set_glass (red, green, blue, alpha);
        }
    }
}
