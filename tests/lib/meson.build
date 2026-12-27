lib_tests = [
    'AppSystemTest',
    'BufferSurfaceTest',
    'ColorTest',
    'CustomCoglVapiTest',
    'GameModeTest',
    'GestureControllerTest',
    'PropertyTargetTest',
    'SessionSettingsTest',
    'SetupTest',
    'ShadowEffectTest',
    'SwipeTriggerTest',
    'ThemeTest',
    'TransitionBuilderTest',
    'WineIconTest',
]

lib_test_sources = []
foreach test : lib_tests
    lib_test_sources += test + '.vala'
endforeach

lib_test_sources += [
    'Main.vala'
]

lib_test_executable = executable(
    'com.oculusdesktop.gala.lib-tests',
    common_test_sources,
    lib_test_sources,
    gala_lib_sources,
    dependencies: gala_base_dep,
    include_directories: include_directories('../../lib'),
    install: false,
)

foreach test : lib_tests
    test(
        test,
        dbus_runner,
        args: ['--', lib_test_executable, 'Gala' + test],
        env: {'GSETTINGS_SCHEMA_DIR': theme_schema_dir},
        depends: theme_schema,
        suite: ['Gala', 'Gala/lib'],
        is_parallel: true
    )
endforeach

