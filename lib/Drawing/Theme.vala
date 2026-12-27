/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Oculus Desktop: the desktop theme (ADR 0051) and the colours Gala takes from it. Downstream only.
 * The values are the ones of oculus-stylesheet, so that what Gala draws sits next to what GTK draws.
 */

namespace Gala.Drawing {
    /** The `theme` setting of io.elementary.settings-daemon.interface. */
    public enum Theme {
        WATSON,
        STAINED_GLASS,
        TOKYO;

        public static Theme from_string (string nick) {
            switch (nick) {
                case "stained-glass":
                    return STAINED_GLASS;
                case "tokyo":
                    return TOKYO;
                default:
                    return WATSON;
            }
        }

        /** A corner radius as the theme has it: Tokyo is square. */
        public int radius (int value) {
            return this == TOKYO ? 0 : value;
        }
    }

    /** A colour with channels from 0 to 1. */
    public struct Rgba {
        public double r;
        public double g;
        public double b;
        public double a;

        /** A colour from 0xRRGGBB and an opacity. */
        public Rgba (uint32 rgb, double alpha = 1.0) {
            r = ((rgb >> 16) & 255) / 255.0;
            g = ((rgb >> 8) & 255) / 255.0;
            b = (rgb & 255) / 255.0;
            a = alpha;
        }

        /** `amount` of the way from this colour to another, as GTK's mix (). */
        public Rgba mix (Rgba other, double amount) {
            var result = Rgba (0);
            result.r = r + (other.r - r) * amount;
            result.g = g + (other.g - g) * amount;
            result.b = b + (other.b - b) * amount;
            result.a = a + (other.a - a) * amount;
            return result;
        }

        /** This colour with its opacity multiplied, as GTK's alpha (). */
        public Rgba fade (double factor) {
            var result = this;
            result.a = a * factor;
            return result;
        }

        /** Darker (or lighter, above 1) by a factor, near enough to GTK's shade () for the greys it is used on. */
        public Rgba shade (double factor) {
            var result = this;
            result.r = double.min (r * factor, 1);
            result.g = double.min (g * factor, 1);
            result.b = double.min (b * factor, 1);
            return result;
        }

        public Cogl.Color to_cogl () {
            return {
                (uint8) Math.round (r * 255), (uint8) Math.round (g * 255),
                (uint8) Math.round (b * 255), (uint8) Math.round (a * 255)
            };
        }
    }

    /** The accent colours of the themes. An accent is named as in the GTK theme that shows it. */
    namespace Accent {
        public const string DEFAULT = "blueberry";

        private const string PREFIX = "io.elementary.stylesheet.";

        /** The accent of a GTK theme name, which the settings daemon sets; the default for any other theme. */
        public string from_gtk_theme (string gtk_theme) {
            if (!gtk_theme.has_prefix (PREFIX)) {
                return DEFAULT;
            }

            var name = gtk_theme.substring (PREFIX.length).split ("-")[0];
            return name in NAMES ? name : DEFAULT;
        }

        public const string[] NAMES = {
            "strawberry", "orange", "banana", "lime", "mint", "blueberry", "bubblegum", "grape", "cocoa", "latte", "slate"
        };

        private Rgba two (uint32 first, uint32 second, double amount) {
            return Rgba (first).mix (Rgba (second), amount);
        }

        /** @accent_color of Watson and Stained Glass. */
        public Rgba watson (string name, bool dark) {
            switch (name) {
                case "strawberry":
                    return two (0xed5353, 0xc6262e, dark ? 0.5 : 0.25);
                case "orange":
                    return dark ? Rgba (0xf37329) : two (0xffa154, 0xf37329, 0.5);
                case "banana":
                    return two (0xf9c440, 0xd48e15, dark ? 0.5 : 0.3);
                case "lime":
                    return two (0x9bdb4d, 0x68b723, dark ? 0.5 : 0.25);
                case "mint":
                    return dark ? two (0x28bca3, 0x0e9a83, 0.25) : two (0x43d6b5, 0x28bca3, 0.75);
                case "bubblegum":
                    return two (0xf4679d, 0xde3e80, dark ? 0.5 : 0.25);
                case "grape":
                    return dark ? Rgba (0xa56de2) : two (0xcd9ef7, 0xa56de2, 0.5);
                case "cocoa":
                    return dark ? two (0x8a715e, 0x715344, 0.25) : Rgba (0x8a715e);
                case "latte":
                    return two (0xe7c591, 0xcfa25e, dark ? 0.5 : 0.25);
                case "slate":
                    return dark ? two (0x95a3ab, 0x667885, 0.5) : Rgba (0x95a3ab);
                default:
                    return two (0x64baff, 0x3689e6, dark ? 0.5 : 0.25);
            }
        }

        /** The same accent retuned for Tokyo. */
        public Rgba tokyo (string name, bool dark) {
            switch (name) {
                case "strawberry":
                    return Rgba (dark ? 0xf7768e : 0xb63737);
                case "orange":
                    return Rgba (dark ? 0xff9e64 : 0x9a5000);
                case "banana":
                    return Rgba (dark ? 0xe0af68 : 0x7c6037);
                case "lime":
                    return Rgba (dark ? 0x9ece6a : 0x526c35);
                case "mint":
                    return Rgba (dark ? 0x73daca : 0x0e715d);
                case "bubblegum":
                    return Rgba (dark ? 0xff75a0 : 0xc5005f);
                case "grape":
                    return Rgba (dark ? 0xbb9af7 : 0x7847bd);
                case "cocoa":
                    return Rgba (dark ? 0xc0a18a : 0x7a5c48);
                case "latte":
                    return Rgba (dark ? 0xcfb99a : 0x756244);
                case "slate":
                    return Rgba (dark ? 0x8a91b8 : 0x5c638a);
                default:
                    return Rgba (dark ? 0x7aa2f7 : 0x2563ba);
            }
        }
    }
}
