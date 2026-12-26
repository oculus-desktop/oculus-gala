dep_scanner = dependency('wayland-scanner', native: true)
prog_scanner = find_program(dep_scanner.get_variable(pkgconfig: 'wayland_scanner'))

protocol_file = files('pantheon-desktop-shell-v1.xml')

pantheon_desktop_shell_sources = []
pantheon_desktop_shell_sources += custom_target(
	'pantheon-desktop-shell-server-protocol.h',
	command: [ prog_scanner, 'server-header', '@INPUT@', '@OUTPUT@' ],
	input: protocol_file,
	output: 'pantheon-desktop-shell-server-protocol.h',
)

output_type = 'private-code'
if dep_scanner.version().version_compare('< 1.14.91')
    output_type = 'code'
endif
pantheon_desktop_shell_sources += custom_target(
	'pantheon-desktop-shell-protocol.c',
	command: [ prog_scanner, output_type, '@INPUT@', '@OUTPUT@' ],
	input: protocol_file,
	output: 'pantheon-desktop-shell-protocol.c',
)

pantheon_desktop_shell_dep = declare_dependency(
    dependencies: [
        vala.find_library('pantheon-desktop-shell', dirs: meson.current_source_dir()),
        dependency('wayland-server'),
    ],
    include_directories: include_directories('.'),
    sources: pantheon_desktop_shell_sources
)

# Oculus Desktop: xdg-decoration-unstable-v1 (server-side decorations) and ext-idle-notify-v1, both served by Gala.
xdg_decoration_sources = []
foreach base : ['xdg-shell', 'xdg-decoration-unstable-v1', 'ext-idle-notify-v1']
    protocol_file = files(base + '.xml')
    xdg_decoration_sources += custom_target(
        base + '-server-protocol.h',
        command: [ prog_scanner, 'server-header', '@INPUT@', '@OUTPUT@' ],
        input: protocol_file,
        output: base + '-server-protocol.h',
    )
    xdg_decoration_sources += custom_target(
        base + '-protocol.c',
        command: [ prog_scanner, output_type, '@INPUT@', '@OUTPUT@' ],
        input: protocol_file,
        output: base + '-protocol.c',
    )
endforeach

xdg_decoration_dep = declare_dependency(
    dependencies: [
        vala.find_library('xdg-decoration', dirs: meson.current_source_dir()),
        vala.find_library('ext-idle-notify', dirs: meson.current_source_dir()),
        dependency('wayland-server'),
    ],
    include_directories: include_directories('.'),
    sources: xdg_decoration_sources
)

# Oculus Desktop: oculus-desktop-shell-v1 (windows drawn on the desktop). Downstream only.
protocol_file = files('oculus-desktop-shell-v1.xml')
oculus_desktop_shell_sources = []
oculus_desktop_shell_sources += custom_target(
    'oculus-desktop-shell-v1-server-protocol.h',
    command: [ prog_scanner, 'server-header', '@INPUT@', '@OUTPUT@' ],
    input: protocol_file,
    output: 'oculus-desktop-shell-v1-server-protocol.h',
)
oculus_desktop_shell_sources += custom_target(
    'oculus-desktop-shell-v1-protocol.c',
    command: [ prog_scanner, output_type, '@INPUT@', '@OUTPUT@' ],
    input: protocol_file,
    output: 'oculus-desktop-shell-v1-protocol.c',
)

oculus_desktop_shell_dep = declare_dependency(
    dependencies: [
        vala.find_library('oculus-desktop-shell', dirs: meson.current_source_dir()),
        dependency('wayland-server'),
    ],
    include_directories: include_directories('.'),
    sources: oculus_desktop_shell_sources
)

# Oculus Desktop: oculus-contrast-v1 (light or dark text over translucent glass). Downstream only.
protocol_file = files('oculus-contrast-v1.xml')
oculus_contrast_sources = []
oculus_contrast_sources += custom_target(
    'oculus-contrast-v1-server-protocol.h',
    command: [ prog_scanner, 'server-header', '@INPUT@', '@OUTPUT@' ],
    input: protocol_file,
    output: 'oculus-contrast-v1-server-protocol.h',
)
oculus_contrast_sources += custom_target(
    'oculus-contrast-v1-protocol.c',
    command: [ prog_scanner, output_type, '@INPUT@', '@OUTPUT@' ],
    input: protocol_file,
    output: 'oculus-contrast-v1-protocol.c',
)

oculus_contrast_dep = declare_dependency(
    dependencies: [
        vala.find_library('oculus-contrast', dirs: meson.current_source_dir()),
        dependency('wayland-server'),
    ],
    include_directories: include_directories('.'),
    sources: oculus_contrast_sources
)
