/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/** A still picture of one window, scaled to fit, as PNG */
namespace Gala.WindowPicture {
    private uint8[]? render (Meta.WindowActor actor, Mtk.Rectangle frame, int max_width, int max_height) {
        // The frame within the actor, which is larger by the window's shadow
        Mtk.Rectangle clip = { frame.x - (int) actor.x, frame.y - (int) actor.y, frame.width, frame.height };

#if HAS_MUTTER51
        var bitmap = actor.paint_to_bitmap (clip, ARGB32_NATIVE);
        if (bitmap == null) {
            return null;
        }
        var data = bitmap.map (Cogl.BufferAccess.READ, (Cogl.BufferMapHint) 0);
        var image = new Cairo.ImageSurface.for_data ((uchar[]) data, Cairo.Format.ARGB32, bitmap.get_width (),
                                                     bitmap.get_height (), bitmap.get_rowstride ());
#else
        var image = (Cairo.ImageSurface?) actor.get_image (clip);
        if (image == null) {
            return null;
        }
#endif
        double source_width = image.get_width (), source_height = image.get_height ();

        // Never larger than it is
        var fit = double.min (1.0, double.min (max_width / source_width, max_height / source_height));
        var picture = new Cairo.ImageSurface (ARGB32, int.max (1, (int) (source_width * fit)),
                                              int.max (1, (int) (source_height * fit)));
        var context = new Cairo.Context (picture);
        context.scale (fit, fit);
        context.set_source_surface (image, 0, 0);
        context.paint ();

#if HAS_MUTTER51
        image.finish ();
        bitmap.unmap ();
#endif

        var png = new ByteArray ();
        var status = picture.write_to_png_stream ((bytes) => {
            png.append (bytes);
            return Cairo.Status.SUCCESS;
        });
        return status == Cairo.Status.SUCCESS ? png.data : null;
    }
}
