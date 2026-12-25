# Standalone: the planner has no Meta dependency, so it needs no mutter test runner.
# meson cannot compile a Vala source that lives outside this directory, so use a copy of it.
vrr_planner_copy = fs.copyfile('../../lib/VrrPlanner.vala', 'VrrPlanner.vala')

vrr_planner_test = executable(
    'com.oculusdesktop.gala.vrr-planner-test',
    'VrrPlannerTest.vala',
    vrr_planner_copy,
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), dependency('gio-2.0'), dependency('gee-0.8')],
    install: false,
)

test('VrrPlanner', vrr_planner_test, suite: ['Gala', 'Gala/vrr'])
