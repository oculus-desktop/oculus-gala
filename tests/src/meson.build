src_tests = [
    'BarrierTest',
    'ContrastTest',
    'DimParentEffectTest',
    'DockIconsTest',
    'HideTrackerTest',
    'FocusBorderTest',
    'ServerTitlebarTest',
    'TitlebarStyleTest',
    'WindowSpikeTest',
    'WindowTrackerTest',
    'TilingManagerTest',
    'TilingTwoMonitorsTest',
]

src_test_sources = ['WindowTestCase.vala']
foreach test : src_tests
    src_test_sources += test + '.vala'
endforeach

src_test_sources += [
    'Main.vala'
]

src_test_executable = executable(
    'com.oculusdesktop.gala.src-tests',
    common_test_sources,
    src_test_sources,
    gala_bin_base_sources,
    config_header,
    dependencies: [gala_dep, gala_base_dep, pantheon_desktop_shell_dep, xdg_decoration_dep, oculus_desktop_shell_dep, oculus_contrast_dep],
    include_directories: include_directories('../../src'),
    install: false,
)

# A real Wayland client for the tests that need windows
test_client = executable(
    'com.oculusdesktop.gala.test-client',
    'TestClient.vala',
    dependencies: [gtk4_dep, glib_dep, gobject_dep],
    install: false,
)

# One that binds oculus-contrast-v1, for ContrastTest
wayland_scanner = find_program('wayland-scanner')
contrast_xml = meson.project_source_root() / 'protocol' / 'oculus-contrast-v1.xml'
contrast_client = executable(
    'com.oculusdesktop.gala.contrast-client',
    'ContrastClient.c',
    custom_target(
        'oculus-contrast-v1-client-protocol.h',
        input: contrast_xml,
        output: 'oculus-contrast-v1-client-protocol.h',
        command: [wayland_scanner, 'client-header', '@INPUT@', '@OUTPUT@'],
    ),
    custom_target(
        'oculus-contrast-v1-client-protocol.c',
        input: contrast_xml,
        output: 'oculus-contrast-v1-client-protocol.c',
        command: [wayland_scanner, 'private-code', '@INPUT@', '@OUTPUT@'],
    ),
    dependencies: [gtk4_dep, dependency('wayland-client')],
    install: false,
)

foreach test : src_tests
    test(
        test,
        dbus_runner,
        args: ['--', src_test_executable, 'Gala' + test],
        env: {
            'GALA_TEST_CLIENT': test_client.full_path(),
            'GALA_CONTRAST_CLIENT': contrast_client.full_path(),
            'GSETTINGS_SCHEMA_DIR': theme_schema_dir
        },
        depends: theme_schema,
        suite: ['Gala', 'Gala/src'],
        is_parallel: true
    )
endforeach

