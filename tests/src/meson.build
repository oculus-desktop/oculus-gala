src_tests = [
    'BarrierTest',
    'DimParentEffectTest',
    'DockIconsTest',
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
    dependencies: [gala_dep, gala_base_dep, pantheon_desktop_shell_dep, xdg_decoration_dep, oculus_desktop_shell_dep],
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

foreach test : src_tests
    test(
        test,
        dbus_runner,
        args: ['--', src_test_executable, 'Gala' + test],
        env: {'GALA_TEST_CLIENT': test_client.full_path()},
        suite: ['Gala', 'Gala/src'],
        is_parallel: true
    )
endforeach

