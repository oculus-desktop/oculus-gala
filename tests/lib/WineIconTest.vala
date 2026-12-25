/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** The icon of a Windows program, read from made-up .exe files and made-up Wine processes. */
public class Gala.WineIconTest : TestCase {
    private const uint32 RSRC_ADDRESS = 0x1000;
    private const uint32 RSRC_OFFSET = 0x200;

    private string dir;

    construct {
        add_test ("largest-png-icon", test_largest);
        add_test ("pe32-plus", test_pe32_plus);
        add_test ("no-png-icon", test_no_png);
        add_test ("not-a-program", test_not_a_program);
        add_test ("process-by-windows-path", test_process);
        add_test ("process-relative-to-cwd", test_process_cwd);
        add_test ("proton-game", test_proton);
    }

    public override void set_up () {
        try {
            dir = DirUtils.make_tmp ("gala-wine-test-XXXXXX");
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    public override void tear_down () {
        remove_tree (File.new_for_path (dir));
    }

    private static void remove_tree (File file) {
        try {
            if (file.query_file_type (NOFOLLOW_SYMLINKS) == DIRECTORY) {
                var children = file.enumerate_children (FileAttribute.STANDARD_NAME, NOFOLLOW_SYMLINKS);
                FileInfo info;
                while ((info = children.next_file ()) != null) {
                    remove_tree (file.get_child (info.get_name ()));
                }
            }

            file.delete ();
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private static void put16 (uint8[] data, int offset, uint value) {
        data[offset] = (uint8) value;
        data[offset + 1] = (uint8) (value >> 8);
    }

    private static void put32 (uint8[] data, int offset, uint32 value) {
        put16 (data, offset, value & 0xffff);
        put16 (data, offset + 2, value >> 16);
    }

    /** A resource directory with entries numbered `ids` pointing at `targets`. */
    private static void put_directory (uint8[] data, int offset, uint32[] ids, uint32[] targets) {
        put16 (data, offset + 14, ids.length);
        for (int i = 0; i < ids.length; i++) {
            put32 (data, offset + 16 + i * 8, ids[i]);
            put32 (data, offset + 20 + i * 8, targets[i]);
        }
    }

    /** A .exe holding one icon group of two images: a small one (id 1) and a 256 px one (id 2). */
    private string write_exe (string name, bool plus, bool small_is_png, bool large_is_png) {
        var data = new uint8[0x800];
        data[0] = 'M';
        data[1] = 'Z';
        put32 (data, 0x3c, 0x40);
        data[0x40] = 'P';
        data[0x41] = 'E';
        put16 (data, 0x46, 1); // sections
        var optional_size = plus ? 240 : 224;
        put16 (data, 0x54, optional_size);
        var optional = 0x58;
        put16 (data, optional, plus ? 0x20b : 0x10b);
        put32 (data, optional + (plus ? 112 : 96) + 16, RSRC_ADDRESS);
        var section = optional + optional_size;
        put32 (data, section + 8, 0x600);
        put32 (data, section + 12, RSRC_ADDRESS);
        put32 (data, section + 16, 0x600);
        put32 (data, section + 20, RSRC_OFFSET);

        // Offsets below are inside the resource section
        var r = (int) RSRC_OFFSET;
        put_directory (data, r, { 3, 14 }, { 0x80000000u | 0x40, 0x80000000u | 0xc0 });
        put_directory (data, r + 0x40, { 1, 2 }, { 0x80000000u | 0x60, 0x80000000u | 0x80 });
        put_directory (data, r + 0x60, { 1033 }, { 0x100 });
        put_directory (data, r + 0x80, { 1033 }, { 0x110 });
        put_directory (data, r + 0xc0, { 100 }, { 0x80000000u | 0xe0 });
        put_directory (data, r + 0xe0, { 1033 }, { 0x120 });

        uint32[] offsets = { 0x200, 0x240, 0x140 };
        uint32[] sizes = { 16, 24, 34 };
        for (int i = 0; i < 3; i++) {
            put32 (data, r + 0x100 + i * 16, RSRC_ADDRESS + offsets[i]);
            put32 (data, r + 0x104 + i * 16, sizes[i]);
        }

        // The group: 3 words, then 14 bytes for each image
        var group = r + 0x140;
        put16 (data, group + 4, 2);
        data[group + 6] = 32;
        put16 (data, group + 6 + 12, 1);
        data[group + 20] = 0; // 0 stands for 256
        put16 (data, group + 20 + 12, 2);

        bool[] png = { small_is_png, large_is_png };
        for (int i = 0; i < 2; i++) {
            var image = r + (int) offsets[i];
            data[image] = png[i] ? 0x89 : 0x28;
            data[image + 1] = 'P';
            data[image + 2] = 'N';
            data[image + 3] = 'G';
        }

        var path = Path.build_filename (dir, name);
        try {
            FileUtils.set_data (path, data);
        } catch (Error e) {
            assert_no_error (e);
        }

        return path;
    }

    private void test_largest () {
        var png = WineIcon.read_icon_png (write_exe ("game.exe", false, true, true));
        assert_nonnull (png);
        assert_cmpint ((int) png.get_size (), CompareOperator.EQ, 24);
        assert_cmpint (png.get_data ()[0], CompareOperator.EQ, 0x89);
    }

    private void test_pe32_plus () {
        // Only the small image is a PNG, so it is the one taken
        var png = WineIcon.read_icon_png (write_exe ("game64.exe", true, true, false));
        assert_nonnull (png);
        assert_cmpint ((int) png.get_size (), CompareOperator.EQ, 16);
    }

    private void test_no_png () {
        assert_null (WineIcon.read_icon_png (write_exe ("old.exe", false, false, false)));
    }

    private void test_not_a_program () {
        var path = Path.build_filename (dir, "text.exe");
        try {
            FileUtils.set_contents (path, string.nfill (100, 'x'));
            assert_null (WineIcon.read_icon_png (path));
            FileUtils.set_contents (path, "MZ");
            assert_null (WineIcon.read_icon_png (path));

            // A header cut off after the DOS part
            var data = new uint8[64];
            data[0] = 'M';
            data[1] = 'Z';
            put32 (data, 0x3c, 0x40);
            FileUtils.set_data (path, data);
            assert_null (WineIcon.read_icon_png (path));
        } catch (Error e) {
            assert_no_error (e);
        }

        assert_null (WineIcon.read_icon_png (Path.build_filename (dir, "missing.exe")));
    }

    /** A process whose command line is `command_line`, as Wine rewrites it. */
    private Subprocess start (string command_line, string cwd, string[] environment) {
        var launcher = new SubprocessLauncher (STDOUT_SILENCE);
        launcher.set_cwd (cwd);
        foreach (unowned var variable in environment) {
            var parts = variable.split ("=", 2);
            launcher.setenv (parts[0], parts[1], true);
        }

        try {
            var process = launcher.spawnv ({ "bash", "-c", "exec -a \"$0\" sleep 30", command_line });
            // Wait for the exec, after which the command line is the given one
            var path = "/proc/%s/cmdline".printf (process.get_identifier ());
            string contents = "";
            for (int i = 0; i < 500 && contents != command_line; i++) {
                Thread.usleep (10000);
                FileUtils.get_contents (path, out contents);
            }
            assert_cmpstr (contents, CompareOperator.EQ, command_line);
            return process;
        } catch (Error e) {
            assert_no_error (e);
            assert_not_reached ();
        }
    }

    /** Waits for it to be gone: one left behind holds the test's output open until it ends by itself. */
    private static void stop (Subprocess process) {
        process.force_exit ();
        try {
            process.wait ();
        } catch (Error e) {
            assert_no_error (e);
        }
    }

    private string make_game (string relative) {
        var path = Path.build_filename (dir, relative);
        DirUtils.create_with_parents (Path.get_dirname (path), 0700);
        try {
            FileUtils.set_contents (path, "MZ");
        } catch (Error e) {
            assert_no_error (e);
        }

        return path;
    }

    private void test_process () {
        var game = make_game ("prefix/drive_c/Games/Great Game/Game.exe");
        // Windows paths do not care about case
        var process = start ("C:\\games\\great game\\GAME.EXE", dir, { "WINEPREFIX=" + Path.build_filename (dir, "prefix") });
        var pid = int.parse (process.get_identifier ());

        assert_cmpstr (WineIcon.exe_of_process (pid, "game.exe"), CompareOperator.EQ, game);
        // Another program's window is not this process
        assert_null (WineIcon.exe_of_process (pid, "other.exe"));
        assert_null (WineIcon.exe_of_process (1, "game.exe"));
        stop (process);
    }

    private void test_process_cwd () {
        var game = make_game ("install/Tool.exe");
        var process = start ("tool.exe", Path.build_filename (dir, "install"), {});

        assert_cmpstr (WineIcon.exe_of_process (int.parse (process.get_identifier ()), "tool.exe"), CompareOperator.EQ, game);
        stop (process);
    }

    private void test_proton () {
        var game = make_game ("Wow.exe");
        var by_drive = "Z:" + game.replace ("/", "\\");
        var process = start (by_drive, "/", { "WINEPREFIX=" + dir, "GAMEID=umu-wowf" });
        var pid = int.parse (process.get_identifier ());

        assert_cmpstr (WineIcon.exe_of_process (pid, "steam_app_wowf"), CompareOperator.EQ, game);
        // A Proton class only matches the process started as that game
        assert_null (WineIcon.exe_of_process (pid, "steam_app_other"));
        // A number is a game of Steam's own, so the class has to name the program
        assert_null (WineIcon.exe_of_process (pid, "steam_app_123"));
        stop (process);
    }
}
