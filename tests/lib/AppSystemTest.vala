/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

public class Gala.AppSystemTest : TestCase {
    construct {
        add_test ("A change to the apps does not add them all again", test_rebuild);
    }

    private static void write_app (string name) {
        var directory = Path.build_filename (Environment.get_user_data_dir (), "applications");
        DirUtils.create_with_parents (directory, 0700);
        try {
            FileUtils.set_contents (Path.build_filename (directory, name),
                                    "[Desktop Entry]\nType=Application\nName=Test\nExec=true\n");
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private void test_rebuild () {
        write_app ("com.example.first.desktop");
        var apps = new AppSystem ();
        var before = apps.n_desktop_files;

        write_app ("com.example.second.desktop");
        var loop = new MainLoop ();
        var poll = Timeout.add (50, () => {
            if (apps.n_desktop_files != before) {
                loop.quit ();
            }

            return Source.CONTINUE;
        });
        var limit = Timeout.add_seconds (15, () => {
            loop.quit ();
            return Source.CONTINUE;
        });
        loop.run ();
        Source.remove (poll);
        Source.remove (limit);

        assert_cmpint (apps.n_desktop_files, CompareOperator.EQ, before + 1);
        foreach (var name in new string[] { "com.example.first.desktop", "com.example.second.desktop" }) {
            FileUtils.remove (Path.build_filename (Environment.get_user_data_dir (), "applications", name));
        }
    }
}
