# Standalone: the layout engine has no Meta dependency, so it needs no mutter test runner.
# meson cannot compile a Vala source that lives outside this directory, so use a copy of it.
tile_layout_copy = fs.copyfile('../../lib/Tiling/TileLayout.vala', 'TileLayout.vala')

tile_layout_test = executable(
    'com.oculusdesktop.gala.tile-layout-test',
    'TileLayoutTest.vala',
    tile_layout_copy,
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), dependency('gio-2.0'), dependency('gee-0.8'), meson.get_compiler('c').find_library('m')],
    install: false,
)

test('TileLayout', tile_layout_test, suite: ['Gala', 'Gala/tiling'])
