/*
 * Copyright 2025-2026 elementary, Inc. <https://elementary.io>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Gala.BackgroundBlurEffect : Clutter.Effect {
    private const float MIN_DOWNSCALE_SIZE = 256.0f;
    private const float MAX_RADIUS = 12.0f;
    private const int FORCE_REFRESH_FRAMES = 2;

    public float blur_radius { get; construct; }
    public float clip_radius { get; construct; }
    public float monitor_scale { get; construct set; }

    private float real_blur_radius;
    private float downscale_factor;

    private int texture_width;
    private int texture_height;

    private Cogl.Framebuffer background_framebuffer;
    private Cogl.Pipeline? background_pipeline;
    private Cogl.Texture background_texture;

    private Cogl.Framebuffer round_framebuffer;
    private Cogl.Pipeline? round_pipeline;
    private Cogl.Texture round_texture;
    private int round_clip_radius_location;
    private int round_actor_size_location;

    // The blur's own passes. Clutter.BlurNode allocates its textures, framebuffers and pipelines anew for every
    // frame, which cost more than drawing them; these are kept until the size changes
    private Cogl.Framebuffer source_framebuffer;
    private Cogl.Framebuffer vertical_framebuffer;
    private Cogl.Framebuffer horizontal_framebuffer;
    private Cogl.Pipeline? copy_pipeline;
    private Cogl.Pipeline? vertical_pipeline;
    private Cogl.Pipeline? horizontal_pipeline;

    private static Cogl.Snippet? gaussian_snippet;

    /** How many times the offscreen buffers have been made: once, until the size changes */
    public uint buffers_built { get; private set; }

    private int frame_counter = 0;
    private float last_box_scale_factor = 1.0f;

    public BackgroundBlurEffect (float blur_radius, float clip_radius, float monitor_scale) {
        Object (blur_radius: blur_radius, clip_radius: clip_radius, monitor_scale: monitor_scale);
    }

    public override void set_actor (Clutter.Actor? new_actor) {
        if (actor != null) {
            actor.notify["width"].disconnect (update_actor_size);
            actor.notify["height"].disconnect (update_actor_size);
            Drawing.StyleManager.get_instance ().theme_changed.disconnect (update_clip_radius);
        }

        base.set_actor (new_actor);

        if (actor != null) {
            actor.notify["width"].connect (update_actor_size);
            actor.notify["height"].connect (update_actor_size);
            construct_pipelines ();
            update_actor_size ();
            // Oculus: square under Tokyo, and following a change of theme
            Drawing.StyleManager.get_instance ().theme_changed.connect (update_clip_radius);
        } else {
            background_pipeline = null;
            round_pipeline = null;
            copy_pipeline = null;
            vertical_pipeline = null;
            horizontal_pipeline = null;
        }

        // Buffers belong to the pipelines just made or dropped
        texture_width = 0;
        texture_height = 0;
    }

    private void construct_pipelines () {
        unowned var ctx = actor.context.get_backend ().get_cogl_context ();

        background_pipeline = new Cogl.Pipeline (ctx);
        background_pipeline.set_layer_null_texture (0);
        background_pipeline.set_layer_filters (0, Cogl.PipelineFilter.LINEAR, Cogl.PipelineFilter.LINEAR);
        background_pipeline.set_layer_wrap_mode (0, Cogl.PipelineWrapMode.CLAMP_TO_EDGE);

        round_pipeline = new Cogl.Pipeline (ctx);
        round_pipeline.set_layer_null_texture (0);
        round_pipeline.set_layer_filters (0, Cogl.PipelineFilter.LINEAR, Cogl.PipelineFilter.LINEAR);
        round_pipeline.set_layer_wrap_mode (0, Cogl.PipelineWrapMode.CLAMP_TO_EDGE);
        round_pipeline.add_snippet (
            new Cogl.Snippet (
                Cogl.SnippetHook.FRAGMENT,
                """
                uniform sampler2D tex;
                uniform vec2 actor_size;
                uniform float clip_radius;

                float rounded_rect_coverage (vec2 p) {
                    float center_left = clip_radius;
                    float center_right = actor_size.x - clip_radius;

                    float center_x;
                    if (p.x < center_left) {
                        center_x = center_left;
                    } else if (p.x > center_right) {
                        center_x = center_right;
                    } else {
                        return 1.0;
                    }

                    float center_top = clip_radius;
                    float center_bottom = actor_size.y - clip_radius;

                    float center_y;
                    if (p.y < center_top) {
                        center_y = center_top;
                    } else if (p.y > center_bottom) {
                        center_y = center_bottom;
                    } else {
                        return 1.0;
                    }

                    vec2 delta = p - vec2 (center_x, center_y);
                    float dist_squared = dot (delta, delta);

                    // Fully outside the circle
                    float outer_radius = clip_radius + 0.5;
                    if (dist_squared >= (outer_radius * outer_radius)) {
                        return 0.0;
                    }

                    // Fully inside the circle
                    float inner_radius = clip_radius - 0.5;
                    if (dist_squared <= (inner_radius * inner_radius)) {
                        return 1.0;
                    }
                    // Only pixels on the edge of the curve need expensive antialiasing
                    return smoothstep (outer_radius, inner_radius, sqrt (dist_squared));
                }
                """,

                """
                vec4 sample = texture2D (tex, cogl_tex_coord0_in.xy);
                vec2 texture_coord = cogl_tex_coord0_in.xy * actor_size;
                float res = rounded_rect_coverage (texture_coord);
                cogl_color_out = sample * cogl_color_in * res;
                """
            )
        );

        copy_pipeline = create_texture_pipeline (ctx);
        vertical_pipeline = create_blur_pipeline (ctx);
        horizontal_pipeline = create_blur_pipeline (ctx);

        round_clip_radius_location = round_pipeline.get_uniform_location ("clip_radius");
        round_actor_size_location = round_pipeline.get_uniform_location ("actor_size");

        update_clip_radius ();

        notify["monitor-scale"].connect (update_clip_radius);
    }

    private static Cogl.Pipeline create_texture_pipeline (Cogl.Context ctx) {
        var pipeline = new Cogl.Pipeline (ctx);
        pipeline.set_layer_null_texture (0);
        pipeline.set_layer_filters (0, Cogl.PipelineFilter.LINEAR, Cogl.PipelineFilter.LINEAR);
        pipeline.set_layer_wrap_mode (0, Cogl.PipelineWrapMode.CLAMP_TO_EDGE);
        return pipeline;
    }

    // One pass of a separable gaussian blur, as Clutter.BlurNode does it (from gnome-shell; K. Turkowski's
    // incremental weights, GPU Gems 3, chapter 40)
    private static Cogl.Pipeline create_blur_pipeline (Cogl.Context ctx) {
        if (gaussian_snippet == null) {
            gaussian_snippet = new Cogl.Snippet (
                Cogl.SnippetHook.TEXTURE_LOOKUP,
                """
                uniform float sigma;
                uniform float pixel_step;
                uniform vec2 direction;
                """,
                null
            );
            gaussian_snippet.set_replace ("""
                vec2 uv = vec2 (cogl_tex_coord.st);

                vec3 gauss_coefficient;
                gauss_coefficient.x = 1.0 / (sqrt (2.0 * 3.14159265) * sigma);
                gauss_coefficient.y = exp (-0.5 / (sigma * sigma));
                gauss_coefficient.z = gauss_coefficient.y * gauss_coefficient.y;

                float gauss_coefficient_total = gauss_coefficient.x;

                vec4 ret = texture2D (cogl_sampler, uv) * gauss_coefficient.x;
                gauss_coefficient.xy *= gauss_coefficient.yz;

                int n_steps = int (ceil (1.5 * sigma)) * 2;

                for (int i = 1; i <= n_steps; i += 2) {
                    float coefficient_subtotal = gauss_coefficient.x;
                    gauss_coefficient.xy *= gauss_coefficient.yz;
                    coefficient_subtotal += gauss_coefficient.x;

                    float gauss_ratio = gauss_coefficient.x / coefficient_subtotal;

                    float foffset = float (i) + gauss_ratio;
                    vec2 offset = direction * foffset * pixel_step;

                    ret += texture2D (cogl_sampler, uv + offset) * coefficient_subtotal;
                    ret += texture2D (cogl_sampler, uv - offset) * coefficient_subtotal;

                    gauss_coefficient_total += 2.0 * coefficient_subtotal;
                    gauss_coefficient.xy *= gauss_coefficient.yz;
                }

                cogl_texel = ret / gauss_coefficient_total;
            """);
        }

        var pipeline = create_texture_pipeline (ctx);
        pipeline.add_layer_snippet (0, gaussian_snippet);
        return pipeline;
    }

    private static void set_blur_uniforms (Cogl.Pipeline pipeline, float sigma, float x, float y, float pixel_step) {
        float[] direction = { x, y };
        pipeline.set_uniform_1f (pipeline.get_uniform_location ("sigma"), sigma);
        pipeline.set_uniform_1f (pipeline.get_uniform_location ("pixel_step"), pixel_step);
        pipeline.set_uniform_float (pipeline.get_uniform_location ("direction"), 2, 1, direction);
    }

    private void update_clip_radius () {
        // Gone while the effect is on no actor
        if (round_pipeline == null) {
            return;
        }

        float[] _clip_radius = { Drawing.StyleManager.get_instance ().theme.radius ((int) clip_radius) * monitor_scale };
        round_pipeline.set_uniform_float (round_clip_radius_location, 1, 1, _clip_radius);

        if (actor != null) {
            actor.queue_redraw ();
        }
    }

    private void update_actor_size () {
        float[] actor_size = {
            actor.width,
            actor.height
        };

        round_pipeline.set_uniform_float (round_actor_size_location, 2, 1, actor_size);
    }

    private void update_actor_box (Clutter.PaintContext paint_context, ref Clutter.ActorBox source_actor_box) {
        float box_scale_factor = 1.0f;
        float origin_x, origin_y;
        float width, height;

        var stage_view = paint_context.get_stage_view ();

        actor.get_transformed_position (out origin_x, out origin_y);
        actor.get_transformed_size (out width, out height);

        if (stage_view != null) {
            Mtk.Rectangle stage_view_layout = {};

            box_scale_factor = stage_view.get_scale ();
            last_box_scale_factor = box_scale_factor;

            stage_view.get_layout (ref stage_view_layout);

            origin_x -= stage_view_layout.x;
            origin_y -= stage_view_layout.y;
        } else {
            /* We're drawing off stage, e.g. during a screenshot.
             * Use last_box_scale_factor as it's probably the most accurate one.
             */
            box_scale_factor = last_box_scale_factor;
        }

        source_actor_box.set_origin (origin_x, origin_y);
        source_actor_box.set_size (width, height);

        source_actor_box.scale (box_scale_factor);

        Clutter.ActorBox.clamp_to_pixel (ref source_actor_box);
    }

    private float calculate_downscale_factor (float width, float height, float radius) {
        float downscale_factor = 1.0f;
        float scaled_width = width;
        float scaled_height = height;
        float scaled_radius = radius;

        /* This is the algorithm used by Firefox; keep downscaling until either the
         * blur radius is lower than the threshold, or the downscaled texture is too
         * small.
         */
        while (
            scaled_radius > MAX_RADIUS &&
            scaled_width > MIN_DOWNSCALE_SIZE &&
            scaled_height > MIN_DOWNSCALE_SIZE
        ) {
            downscale_factor *= 2.0f;

            scaled_width = width / downscale_factor;
            scaled_height = height / downscale_factor;
            scaled_radius = radius / downscale_factor;
        }

        return downscale_factor;
    }

    private void setup_projection_matrix (Cogl.Framebuffer framebuffer, float width, float height) {
        Graphene.Matrix projection = {};
        projection.init_translate ({ -width / 2.0f, -height / 2.0f, 0.0f });
        projection.scale (2.0f / width, -2.0f / height, 1.0f);

        framebuffer.set_projection_matrix (projection);
    }

    private bool update_rounded_fbo (int width, int height, float downscale_factor) {
        if (
            texture_width == width &&
            texture_height == height &&
            this.downscale_factor == downscale_factor &&
            round_framebuffer != null
        ) {
            return true;
        }

        unowned var ctx = actor.context.get_backend ().get_cogl_context ();

        var new_width = (int) Math.floorf (width / downscale_factor);
        var new_height = (int) Math.floorf (height / downscale_factor);

        round_texture = new Cogl.Texture2D.with_size (ctx, new_width, new_height);
        round_pipeline.set_layer_texture (0, round_texture);
        round_framebuffer = new Cogl.Offscreen.with_texture (round_texture);

        setup_projection_matrix (round_framebuffer, new_width, new_height);

        var source_texture = new Cogl.Texture2D.with_size (ctx, new_width, new_height);
        source_framebuffer = new Cogl.Offscreen.with_texture (source_texture);
        setup_projection_matrix (source_framebuffer, new_width, new_height);
        vertical_pipeline.set_layer_texture (0, source_texture);

        var vertical_texture = new Cogl.Texture2D.with_size (ctx, new_width, new_height);
        vertical_framebuffer = new Cogl.Offscreen.with_texture (vertical_texture);
        setup_projection_matrix (vertical_framebuffer, new_width, new_height);
        horizontal_pipeline.set_layer_texture (0, vertical_texture);

        var horizontal_texture = new Cogl.Texture2D.with_size (ctx, new_width, new_height);
        horizontal_framebuffer = new Cogl.Offscreen.with_texture (horizontal_texture);
        setup_projection_matrix (horizontal_framebuffer, new_width, new_height);
        copy_pipeline.set_layer_texture (0, horizontal_texture);

        buffers_built++;

        return true;
    }

    private bool update_background_fbo (int width, int height) {
        if (
            texture_width == width &&
            texture_height == height &&
            background_framebuffer != null
        ) {
            return true;
        }

        unowned var ctx = actor.context.get_backend ().get_cogl_context ();

        background_texture = new Cogl.Texture2D.with_size (ctx, width, height);

        background_pipeline.set_layer_texture (0, background_texture);
        background_framebuffer = new Cogl.Offscreen.with_texture (background_texture);

        setup_projection_matrix (background_framebuffer, width, height);

        return true;
    }

    private bool update_framebuffers (Clutter.PaintContext paint_context, Clutter.ActorBox actor_box) {
        var width = (int) actor_box.get_width ();
        var height = (int) actor_box.get_height ();

        if (width <= 0 || height <= 0) {
            warning ("BackgroundBlurEffect: Couldn't update framebuffers, incorrect size");
            return false;
        }

        var downscale_factor = calculate_downscale_factor (width, height, real_blur_radius);

        var updated = update_rounded_fbo (width, height, downscale_factor) && update_background_fbo (width, height);

        texture_width = width;
        texture_height = height;
        this.downscale_factor = downscale_factor;

        return updated;
    }

    private Clutter.PaintNode create_blur_nodes (Clutter.PaintNode node) {
        float width, height;
        actor.get_size (out width, out height);

        float blur_width = round_texture.get_width ();
        float blur_height = round_texture.get_height ();
        var sigma = real_blur_radius / downscale_factor / 2.0f;

        var round_node = new Clutter.LayerNode.to_framebuffer (round_framebuffer, round_pipeline);
        round_node.add_rectangle ({ 0.0f, 0.0f, width, height });

        // Each node draws its children into its own buffer and that buffer into its parent's, so the tree reads
        // backwards: the background goes to the source, then down, then across, then into the rounded corners
        Clutter.PaintNode innermost;
        if (sigma > float.EPSILON) {
            set_blur_uniforms (vertical_pipeline, sigma, 0.0f, 1.0f, 1.0f / blur_height);
            set_blur_uniforms (horizontal_pipeline, sigma, 1.0f, 0.0f, 1.0f / blur_width);

            var copy_node = new Clutter.LayerNode.to_framebuffer (horizontal_framebuffer, copy_pipeline);
            copy_node.add_rectangle ({ 0.0f, 0.0f, blur_width, blur_height });
            round_node.add_child (copy_node);

            var horizontal_node = new Clutter.LayerNode.to_framebuffer (vertical_framebuffer, horizontal_pipeline);
            horizontal_node.add_rectangle ({ 0.0f, 0.0f, blur_width, blur_height });
            copy_node.add_child (horizontal_node);

            var vertical_node = new Clutter.LayerNode.to_framebuffer (source_framebuffer, vertical_pipeline);
            vertical_node.add_rectangle ({ 0.0f, 0.0f, blur_width, blur_height });
            horizontal_node.add_child (vertical_node);
            innermost = vertical_node;
        } else {
            // Nothing to blur: the background goes straight to what is copied
            var copy_node = new Clutter.LayerNode.to_framebuffer (horizontal_framebuffer, copy_pipeline);
            copy_node.add_rectangle ({ 0.0f, 0.0f, blur_width, blur_height });
            round_node.add_child (copy_node);
            innermost = copy_node;
        }

        node.add_child (round_node);

        return innermost;
    }

    private void add_actor_node (Clutter.PaintNode node) {
        var actor_node = new Clutter.ActorNode (actor, -1);
        node.add_child (actor_node);
    }

    private void paint_background (Clutter.PaintNode node, Clutter.PaintContext paint_context, Clutter.ActorBox source_actor_box) {
        float transformed_x, transformed_y, transformed_width, transformed_height;

        source_actor_box.get_origin (out transformed_x, out transformed_y);
        source_actor_box.get_size (out transformed_width, out transformed_height);

        /* Background layer node */
        var background_node = new Clutter.LayerNode.to_framebuffer (background_framebuffer, background_pipeline);
        node.add_child (background_node);
        background_node.add_rectangle ({ 0.0f, 0.0f, texture_width / downscale_factor, texture_height / downscale_factor });

        /* Blit node */
        var blit_node = new Clutter.BlitNode (paint_context.get_framebuffer ());
        background_node.add_child (blit_node);
        blit_node.add_blit_rectangle (
            (int) transformed_x,
            (int) transformed_y,
            0, 0,
            (int) transformed_width,
            (int) transformed_height
        );
    }

    public override void paint_node (Clutter.PaintNode node, Clutter.PaintContext paint_context, Clutter.EffectPaintFlags flags) {
        if (blur_radius <= 0) {
            // fallback to drawing actor
            add_actor_node (node);
            return;
        }

        var total_scale = double.min (actor.scale_x, actor.scale_y);
        Clutter.Actor? parent = actor;
        while ((parent = parent.get_parent ()) != null) {
            total_scale *= double.min (parent.scale_x, parent.scale_y);
        }

        var relative_opacity = (float) actor.opacity / 255.0f;
        real_blur_radius = blur_radius * (float) Math.pow (relative_opacity, 2) * monitor_scale * (float) total_scale;

        Clutter.ActorBox source_actor_box = {};
        update_actor_box (paint_context, ref source_actor_box);

        /* Failing to create or update the offscreen framebuffers prevents
         * the entire effect to be applied.
         */
        if (!update_framebuffers (paint_context, source_actor_box)) {
            add_actor_node (node);
            return;
        }

        var blur_node = create_blur_nodes (node);
        paint_background (blur_node, paint_context, source_actor_box);
        add_actor_node (node);
    }

    public override void paint (Clutter.PaintNode node, Clutter.PaintContext paint_context, Clutter.EffectPaintFlags flags) {
        if (frame_counter == 0) {
            frame_counter = FORCE_REFRESH_FRAMES;
            queue_repaint ();
        } else {
            frame_counter--;
        }

        base.paint (node, paint_context, flags);
    }
}
