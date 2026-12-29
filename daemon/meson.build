gala_daemon_sources = files(
    'Application.vala',
    'DisplayConfig.vala',
    'DBus.vala',
    'Window.vala',
    'IBus' / 'Candidate.vala',
    'IBus' / 'CandidateArea.vala',
    'IBus' / 'CandidateBox.vala',
    'IBus' / 'IBusService.vala',
    'IBus' / 'IBusCandidateWindow.vala',
    'OSK' / 'InputManager.vala',
    'OSK' / 'ModelManager.vala',
    'OSK' / 'OSKManager.vala',
    'OSK' / 'OSKService.vala',
    'OSK' / 'KeyboardModel' / 'Key.vala',
    'OSK' / 'KeyboardModel' / 'KeyboardModel.vala',
    'OSK' / 'KeyboardModel' / 'KeyboardModelBuilder.vala',
    'OSK' / 'KeyboardModel' / 'KeyboardView.vala',
    'OSK' / 'Parsers' / 'GnomeOSKParser.vala',
    'OSK' / 'Window' / 'OSKWindow.vala',
    'OSK' / 'Window' / 'Keyboard' / 'Keyboard.vala',
    'OSK' / 'Window' / 'Keyboard' / 'KeyButton.vala',
    'OSK' / 'Window' / 'Keyboard' / 'ViewContainer.vala',
)

gtk4_dep = dependency('gtk4')
granite_dep = dependency('granite-9', version: '>= 9.0.0')
json_dep = dependency('json-glib-1.0')

gala_daemon_deps = [gtk4_dep, granite_dep, ibus_dep, json_dep]

executable(
    'gala-daemon',
    gala_daemon_sources,
    'Main.vala',
    config_header,
    gala_resources,
    osk_resources,
    dependencies: gala_daemon_deps,
    install: true
)
