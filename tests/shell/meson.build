# The whole shell: the real window manager plugin inside a headless Mutter, with real client windows, virtual
# input devices and the private session and system buses of the runner.
shell_tests = [
    'ShellEfficiencyTest',
    'ShellGreeterTest',
    'ShellOverviewTest',
    'ShellScreenshotTest',
    'ShellServicesTest',
    'ShellSessionTest',
    'ShellStartTest',
    'ShellWindowManagerTest',
]

shell_test_sources = [
    fs.copyfile('../src/WindowTestCase.vala', 'WindowTestCase.vala'),
    files('ShellTestCase.vala', 'Fakes.vala', 'Main.vala'),
]
foreach test : shell_tests
    shell_test_sources += files(test + '.vala')
endforeach

shell_test_executable = executable(
    'com.oculusdesktop.gala.shell-tests',
    common_test_sources,
    shell_test_sources,
    gala_bin_base_sources,
    config_header,
    dependencies: [gala_dep, gala_base_dep, pantheon_desktop_shell_dep, xdg_decoration_dep, oculus_desktop_shell_dep, oculus_contrast_dep],
    include_directories: include_directories('../../src'),
    build_by_default: false,
    install: false,
)

# Gala's own settings schema, which is not installed while testing
shell_schema_xml = fs.copyfile('../../data/gala.gschema.xml', 'gala.gschema.xml')
shell_schemas = custom_target(
    'shell-test-schemas',
    input: shell_schema_xml,
    output: 'gschemas.compiled',
    command: [find_program('glib-compile-schemas'), '--strict', '--targetdir=@OUTDIR@', meson.current_build_dir()],
    build_by_default: false,
)

foreach test : shell_tests
    test(
        test,
        dbus_runner,
        args: ['--', shell_test_executable, 'Gala' + test],
        env: {
            'GALA_TEST_CLIENT': test_client.full_path(),
            'GSETTINGS_SCHEMA_DIR': meson.current_build_dir(),
            'GSETTINGS_BACKEND': 'memory',
        },
        depends: [test_client, shell_schemas],
        suite: ['Gala', 'Gala/shell'],
        # Each runs a whole compositor, so a loaded machine does not make them time out
        timeout: 120,
        is_parallel: true
    )
endforeach
