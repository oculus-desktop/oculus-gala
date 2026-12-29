test(
    'DaemonStartup',
    executable(
        'com.oculusdesktop.gala.daemon-test',
        'StartupTest.vala',
        gala_daemon_sources,
        config_header,
        gala_resources,
        osk_resources,
        dependencies: gala_daemon_deps,
        install: false,
    ),
    env: {'GSETTINGS_BACKEND': 'memory'},
    suite: ['Gala', 'Gala/daemon'],
)
