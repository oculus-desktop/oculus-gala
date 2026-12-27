/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: what the server-side titlebar looks like under each theme. Downstream only.
 *
 * The values are those of oculus-stylesheet's header bar, window controls and window.csd, so that a decorated window
 * sits next to a native one. Sizes are logical pixels.
 */

public struct Gala.TitlebarStyle {
    /** How much accent is in Stained Glass, and how much of what is behind it is covered. */
    private const double GLASS_STAIN = 0.1;
    private const double GLASS_OPACITY = 0.75;

    public int corner_radius;
    public int button_radius;
    /** The bar's own colour; see-through under Stained Glass, which then asks for blur. */
    public Drawing.Rgba background;
    public bool blur;
    /** The sheen laid over the background, from the top to the bottom. */
    public Drawing.Rgba gradient_top;
    public Drawing.Rgba gradient_bottom;
    /** One pixel inside the top, the bottom and the sides. */
    public Drawing.Rgba highlight_top;
    public Drawing.Rgba highlight_bottom;
    public Drawing.Rgba highlight_side;
    /** The line between the bar and the content. */
    public Drawing.Rgba separator;
    /** The line around the whole window. */
    public Drawing.Rgba outline;
    public Drawing.Rgba text;
    public Drawing.Rgba text_shadow;
    public Drawing.Rgba hover;
    public Drawing.Rgba pressed;
    public Drawing.Rgba close_hover;
    public Drawing.Rgba close_hover_icon;
    public uint8 shadow_opacity;

    public static TitlebarStyle create (
        Drawing.Theme theme, bool dark, bool focused, bool high_contrast, string accent_name
    ) {
        var tokyo = theme == TOKYO;

        Drawing.Rgba primary, text, highlight, outline;
        if (tokyo) {
            primary = Drawing.Rgba (dark ? 0x16161e : 0xd0d5e3);
            text = Drawing.Rgba (dark ? 0xc0caf5 : 0x343b58);
            highlight = Drawing.Rgba (0xffffff, 0);
            outline = Drawing.Rgba (dark ? 0x3b4261 : 0xa8aecb);
        } else {
            primary = Drawing.Rgba (dark ? 0x2a2a2a : 0xdfdfdf);
            text = Drawing.Rgba (dark ? 0xffffff : 0x333333);
            highlight = Drawing.Rgba (0xffffff, dark ? 0.2 : 1);
            outline = Drawing.Rgba (0x000000, dark ? 0.75 : 0.2);
        }

        var none = Drawing.Rgba (0x000000, 0);

        var style = TitlebarStyle () {
            corner_radius = theme.radius (6),
            button_radius = theme.radius (6),
            background = primary,
            blur = false,
            gradient_top = highlight.fade (focused ? 0.2 : 0.35),
            gradient_bottom = highlight.fade (focused ? 0 : 0.3),
            highlight_top = highlight.fade (0.3),
            highlight_bottom = highlight.fade (0.2),
            highlight_side = highlight.fade (0.07),
            outline = outline,
            text = text,
            text_shadow = dark ? Drawing.Rgba (0x000000, 0.67) : Drawing.Rgba (0xffffff, 0.5),
            hover = text.fade (0.1),
            pressed = text.fade (0.15),
            shadow_opacity = focused ? 255 : 150
        };
        style.separator = focused
            ? (dark ? primary.shade (0.5).fade (0.5) : primary.shade (0.7).fade (0.4))
            : primary.shade (0.7).fade (0.3);
        style.close_hover = style.hover;
        style.close_hover_icon = text;

        if (tokyo) {
            style.text_shadow = none;
            style.close_hover = Drawing.Rgba (dark ? 0xf7768e : 0xb63737);
            style.close_hover_icon = Drawing.Rgba (dark ? 0x16161e : 0xffffff);
        }

        if (theme == STAINED_GLASS && !high_contrast) {
            style.background = primary.mix (Drawing.Accent.watson (accent_name, dark), GLASS_STAIN).fade (GLASS_OPACITY);
            style.blur = true;
        }

        if (high_contrast) {
            style.text = Drawing.Rgba (dark ? 0xffffff : 0x000000);
            style.text_shadow = none;
            style.close_hover_icon = tokyo ? style.close_hover_icon : style.text;
            if (tokyo) {
                style.outline = Drawing.Rgba (dark ? 0xa9b1d6 : 0x4c5478);
            } else {
                style.outline = dark ? Drawing.Rgba (0xffffff, 0.5) : Drawing.Rgba (0x000000, 0.6);
            }

            style.separator = style.outline;
        }

        return style;
    }
}
