/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/**
 * The icon of a Windows program that runs under Wine or Proton.
 *
 * Wine sets _NET_WM_ICON for its windows, but only at the size of a system icon (32x32), while the program's
 * .exe holds the icons Windows shows (up to 256x256). This reads the largest one from the resources of the .exe
 * of the process that owns the window. Nothing is run and only the resource directory and the icon image are read.
 */
public class Gala.WineIcon : Object {
    private const int MAX_PNG_SIZE = 4 * 1024 * 1024;
    private const int RT_ICON = 3;
    private const int RT_GROUP_ICON = 14;

    private static HashTable<string, Bytes?>? cache = null;

    private struct Location {
        int64 offset;
        uint32 size;
    }

    private struct Section {
        uint32 virtual_address;
        uint32 virtual_size;
        uint32 raw_size;
        uint32 raw_pointer;
    }

    private const string PROTON_CLASS_PREFIX = "steam_app_";

    /**
     * Whether the window looks like one of a Windows program: Wine names the class after the .exe, Proton after
     * the game it was started as.
     */
    public static bool is_wine_window (Meta.Window window) {
        if (window.get_client_type () != Meta.WindowClientType.X11) {
            return false;
        }

        unowned var wm_class = window.get_wm_class ();
        return wm_class != null && (wm_class.down ().has_suffix (".exe") || proton_id (wm_class) != null);
    }

    /**
     * The id in the class of a game that Proton runs for a launcher other than Steam, such as "wowf" in
     * steam_app_wowf. A number is a game of Steam's own, which stays with Steam unless it has a desktop file.
     */
    private static string? proton_id (string wm_class) {
        if (!wm_class.has_prefix (PROTON_CLASS_PREFIX)) {
            return null;
        }

        var id = wm_class.substring (PROTON_CLASS_PREFIX.length);
        for (int i = 0; i < id.length; i++) {
            if (!id[i].isdigit ()) {
                return id;
            }
        }

        return null;
    }

    /**
     * The icon from the .exe of the program that owns the window, as PNG, or null if there is none.
     * The result (also a miss) is remembered for the .exe.
     */
    public static Bytes? get_png (Meta.Window window) {
        if (!is_wine_window (window)) {
            return null;
        }

        var exe = find_exe (window);
        if (exe == null) {
            return null;
        }

        if (cache == null) {
            cache = new HashTable<string, Bytes?> (str_hash, str_equal);
        }

        if (cache.contains (exe)) {
            return cache[exe];
        }

        var png = read_icon_png (exe);
        cache[exe] = png;
        return png;
    }

    /** The file of the .exe the window's process was started from, on the host's file system. */
    private static string? find_exe (Meta.Window window) {
        unowned var wm_class = window.get_wm_class ();
        var pid = (int) window.get_pid ();

        var exe = exe_of_process (pid, wm_class);
        if (exe != null) {
            return exe;
        }

        // The pid of a window is the one inside the sandbox of its app; the host knows the process by another number
        try {
            var dir = Dir.open ("/proc");
            string? name;
            while ((name = dir.read_name ()) != null) {
                var host_pid = int.parse (name);
                if (host_pid <= 1 || host_pid == pid) {
                    continue;
                }

                if (!is_pid_in_namespace_as (host_pid, pid)) {
                    continue;
                }

                exe = exe_of_process (host_pid, wm_class);
                if (exe != null) {
                    return exe;
                }
            }
        } catch (FileError e) {
            debug ("Could not look through the processes: %s", e.message);
        }

        return null;
    }

    /** NSpid lists the pid in every namespace, from the host's down to the process's own. */
    private static bool is_pid_in_namespace_as (int host_pid, int inner_pid) {
        string status;
        try {
            FileUtils.get_contents ("/proc/%d/status".printf (host_pid), out status);
        } catch (FileError e) {
            return false;
        }

        foreach (unowned var line in status.split ("\n")) {
            if (line.has_prefix ("NSpid:")) {
                var parts = line.substring (6).strip ().split_set (" \t");
                return parts.length > 1 && int.parse (parts[parts.length - 1]) == inner_pid;
            }
        }

        return false;
    }

    private static bool is_started_as (int pid, string id) {
        string environ;
        size_t length;
        try {
            FileUtils.get_contents ("/proc/%d/environ".printf (pid), out environ, out length);
        } catch (FileError e) {
            return false;
        }

        var offset = 0;
        while (offset < (int) length) {
            var entry = (string) ((uint8*) environ + offset);
            if (entry == "SteamAppId=" + id || entry == "GAMEID=umu-" + id) {
                return true;
            }

            offset += entry.length + 1;
        }

        return false;
    }

    internal static string? exe_of_process (int pid, string wm_class) {
        if (pid <= 1) {
            return null;
        }

        string cmdline;
        size_t length;
        try {
            FileUtils.get_contents ("/proc/%d/cmdline".printf (pid), out cmdline, out length);
        } catch (FileError e) {
            return null;
        }

        // Wine rewrites the command line of its processes to the Windows path of the program
        var arg = (string) cmdline;
        if (arg == "" || !arg.down ().has_suffix (".exe")) {
            return null;
        }

        var windows_name = arg.substring (arg.last_index_of_char ('\\') + 1);
        var id = proton_id (wm_class);
        // A Proton class does not name the program, so the process has to have been started as that game
        if (id == null ? windows_name.down () != wm_class.down () : !is_started_as (pid, id)) {
            return null;
        }

        var cwd = "/proc/%d/cwd".printf (pid);
        string? prefix = null;
        try {
            string environ;
            size_t env_length;
            FileUtils.get_contents ("/proc/%d/environ".printf (pid), out environ, out env_length);
            var offset = 0;
            while (offset < (int) env_length) {
                var entry = (string) ((uint8*) environ + offset);
                if (entry.has_prefix ("WINEPREFIX=")) {
                    prefix = entry.substring (11);
                    break;
                }

                offset += entry.length + 1;
            }
        } catch (FileError e) {
            // No prefix: the working directory still tells where the program is
        }

        // C:\Program Files\Game\Game.exe
        if (prefix != null && arg.length > 3 && arg[1] == ':' && arg[2] == '\\') {
            var drive = arg[0].tolower ();
            var rest = arg.substring (3).replace ("\\", "/");
            string root;
            if (drive == 'z') {
                root = "/";
            } else if (drive == 'c') {
                root = Path.build_filename (prefix, "drive_c");
            } else {
                var link = Path.build_filename (prefix, "dosdevices", "%c:".printf (drive));
                try {
                    root = FileUtils.read_link (link);
                } catch (FileError e) {
                    root = "";
                }
            }

            var found = find_case_insensitive (root, rest);
            if (found != null) {
                return found;
            }
        }

        // Relative to the working directory of the process
        try {
            var dir = FileUtils.read_link (cwd);
            return find_case_insensitive (dir, windows_name);
        } catch (FileError e) {
            return null;
        }
    }

    /** Windows paths do not care about case, the host's file system does. */
    private static string? find_case_insensitive (string root, string relative) {
        if (root == "") {
            return null;
        }

        var path = root;
        foreach (unowned var part in relative.split ("/")) {
            if (part == "") {
                continue;
            }

            var next = Path.build_filename (path, part);
            if (!FileUtils.test (next, FileTest.EXISTS)) {
                string? match = null;
                try {
                    var dir = Dir.open (path);
                    string? name;
                    while ((name = dir.read_name ()) != null) {
                        if (name.down () == part.down ()) {
                            match = name;
                            break;
                        }
                    }
                } catch (FileError e) {
                    return null;
                }

                if (match == null) {
                    return null;
                }

                next = Path.build_filename (path, match);
            }

            path = next;
        }

        return FileUtils.test (path, FileTest.IS_REGULAR) ? path : null;
    }

    // --- The resources of a PE file (the format of .exe) ---

    internal static Bytes? read_icon_png (string exe) {
        var file = FileStream.open (exe, "rb");
        if (file == null) {
            return null;
        }

        uint8[] dos = new uint8[64];
        if (file.read (dos) != 64 || dos[0] != 'M' || dos[1] != 'Z') {
            return null;
        }

        var pe_offset = read_u32 (dos, 0x3c);
        if (file.seek (pe_offset, FileSeek.SET) != 0) {
            return null;
        }

        uint8[] head = new uint8[24];
        if (file.read (head) != 24 || head[0] != 'P' || head[1] != 'E') {
            return null;
        }

        var section_count = read_u16 (head, 6);
        var optional_size = read_u16 (head, 20);
        if (optional_size < 112 || section_count == 0 || section_count > 96) {
            return null;
        }

        uint8[] optional = new uint8[optional_size];
        if (file.read (optional) != optional_size) {
            return null;
        }

        // The resource table is the third entry of the data directories, after the exports and the imports
        var is_pe32_plus = read_u16 (optional, 0) == 0x20b;
        var directories = is_pe32_plus ? 112 : 96;
        if (optional_size < directories + 24) {
            return null;
        }

        var resource_rva = read_u32 (optional, directories + 16);
        if (resource_rva == 0) {
            return null;
        }

        var sections = new Section[section_count];
        for (var i = 0; i < section_count; i++) {
            uint8[] raw = new uint8[40];
            if (file.read (raw) != 40) {
                return null;
            }

            sections[i] = { read_u32 (raw, 12), read_u32 (raw, 8), read_u32 (raw, 16), read_u32 (raw, 20) };
        }

        var base_offset = rva_to_offset (sections, resource_rva);
        if (base_offset < 0) {
            return null;
        }

        // type -> id -> language -> data entry
        var icon_data = new HashTable<int, Location?> (direct_hash, direct_equal);
        Location? group = null;
        foreach (var type_entry in directory_entries (file, base_offset, 0)) {
            if (type_entry.id != RT_ICON && type_entry.id != RT_GROUP_ICON) {
                continue;
            }

            foreach (var id_entry in directory_entries (file, base_offset, type_entry.target)) {
                foreach (var language_entry in directory_entries (file, base_offset, id_entry.target)) {
                    uint8[] data_entry = new uint8[8];
                    if (!read_at (file, base_offset + (language_entry.target & 0x7fffffff), data_entry)) {
                        continue;
                    }

                    var location = rva_to_offset (sections, read_u32 (data_entry, 0));
                    if (location < 0) {
                        continue;
                    }

                    if (type_entry.id == RT_ICON) {
                        icon_data[(int) id_entry.id] = Location () { offset = location, size = read_u32 (data_entry, 4) };
                    } else if (group == null) {
                        // The first icon group is the one Windows uses for the program
                        group = Location () { offset = location, size = read_u32 (data_entry, 4) };
                    }
                }
            }
        }

        if (group == null || group.size < 6 || group.size > 4096) {
            return null;
        }

        uint8[] group_data = new uint8[group.size];
        if (!read_at (file, group.offset, group_data)) {
            return null;
        }

        // GRPICONDIR: the images of the icon, each with its size and the id of the RT_ICON that holds it
        var count = read_u16 (group_data, 4);
        uint best_width = 0;
        int best_id = 0;
        for (var i = 0; i < count && 6 + (i + 1) * 14 <= group_data.length; i++) {
            var entry = 6 + i * 14;
            var width = group_data[entry] == 0 ? 256 : (uint) group_data[entry];
            var id = (int) read_u16 (group_data, entry + 12);
            if (width >= best_width && icon_data.contains (id)) {
                var location = icon_data[id];
                // Only the PNG images of Vista and newer are taken: they need no conversion
                uint8[] signature = new uint8[8];
                if (location.size > 8 && location.size <= MAX_PNG_SIZE && read_at (file, location.offset, signature)
                    && signature[0] == 0x89 && signature[1] == 'P' && signature[2] == 'N' && signature[3] == 'G') {
                    best_width = width;
                    best_id = id;
                }
            }
        }

        if (best_id == 0) {
            return null;
        }

        var best = icon_data[best_id];
        uint8[] png = new uint8[best.size];
        if (!read_at (file, best.offset, png)) {
            return null;
        }

        return new Bytes.take ((owned) png);
    }

    private struct DirectoryEntry {
        uint32 id;
        uint32 target;
    }

    /** The entries of a resource directory at the given offset into the resource section, ids only (names are skipped). */
    private static DirectoryEntry[] directory_entries (FileStream file, int64 base_offset, uint32 directory) {
        DirectoryEntry[] result = {};

        uint8[] head = new uint8[16];
        if (!read_at (file, base_offset + (directory & 0x7fffffff), head)) {
            return result;
        }

        var count = (uint) read_u16 (head, 12) + read_u16 (head, 14);
        if (count > 512) {
            return result;
        }

        uint8[] entries = new uint8[count * 8];
        if (count == 0 || !read_at (file, base_offset + (directory & 0x7fffffff) + 16, entries)) {
            return result;
        }

        for (var i = 0; i < count; i++) {
            var name_or_id = read_u32 (entries, i * 8);
            if ((name_or_id & 0x80000000) != 0) {
                continue;
            }

            result += DirectoryEntry () { id = name_or_id, target = read_u32 (entries, i * 8 + 4) };
        }

        return result;
    }

    private static int64 rva_to_offset (Section[] sections, uint32 rva) {
        foreach (var section in sections) {
            var size = uint32.max (section.virtual_size, section.raw_size);
            if (rva >= section.virtual_address && rva < section.virtual_address + size) {
                return (int64) section.raw_pointer + (rva - section.virtual_address);
            }
        }

        return -1;
    }

    private static bool read_at (FileStream file, int64 offset, uint8[] buffer) {
        return file.seek ((long) offset, FileSeek.SET) == 0 && file.read (buffer) == buffer.length;
    }

    private static uint32 read_u16 (uint8[] data, int offset) {
        return data[offset] | (data[offset + 1] << 8);
    }

    private static uint32 read_u32 (uint8[] data, int offset) {
        return data[offset] | (data[offset + 1] << 8) | (data[offset + 2] << 16) | ((uint32) data[offset + 3] << 24);
    }
}
