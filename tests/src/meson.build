src_tests = [
    'BarrierTest',
    'DimParentEffectTest',
]

src_test_sources = []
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
    dependencies: [gala_dep, gala_base_dep, pantheon_desktop_shell_dep, xdg_decoration_dep],
    include_directories: include_directories('../../src'),
    install: false,
)

foreach test : src_tests
    test(test, dbus_runner, args: ['--', src_test_executable, 'Gala' + test], suite: ['Gala', 'Gala/src'], is_parallel: true)
endforeach

