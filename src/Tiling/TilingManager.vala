/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling): not for elementary upstream.
 * Removal condition: elementary ships its own auto-tiling in Gala.
 */

/**
 * How the tiling manager is set up. Gala fills it from GSettings; tests fill it by hand.
 */
public class Gala.Tiling.TilingSettings : Object {
    /** Space between tiled windows and around them, in logical pixels. */
    public int gap { get; set; default = 4; }

    /** Whether a workspace tiles from the start. */
    public bool default_enabled { get; set; default = false; }

    /** Whether a frame is drawn around the focused tiled window. */
    public bool active_hint { get; set; default = true; }

    /** Application ids and window classes that are never tiled. */
    public string[] float_app_ids { get; set; default = {}; }

    public static TilingSettings from_gsettings (GLib.Settings settings) {
        var result = new TilingSettings ();
        settings.bind ("tiling-gap", result, "gap", DEFAULT);
        settings.bind ("tiling-default", result, "default-enabled", DEFAULT);
        settings.bind ("tiling-float-app-ids", result, "float-app-ids", DEFAULT);
        settings.bind ("tiling-active-hint", result, "active-hint", DEFAULT);
        return result;
    }
}

/**
 * Auto-tiling (docs/adr/0018-gala-auto-tiling.md). Keeps one {@link TileLayout} per workspace and monitor for the
 * workspaces that have tiling switched on, and moves the windows to where the layout puts them.
 *
 * All work goes through one coalesced pass before redraw. A window that does not take the size it was given is
 * handled by a small state machine: the layout learns its minimum size, and a window that keeps fighting back, or
 * that cannot fit at all, is floated instead of being resized forever.
 */
public class Gala.Tiling.TilingManager : Object {
    /** Sizes and positions this close to the request count as equal (fractional scaling rounds). */
    private const int TOLERANCE = 2;
    /** How long a window gets to answer a resize before it is checked. */
    private const uint VERIFY_DELAY_MS = 100;
    /** This many corrections for one window within {@link CORRECTION_WINDOW_MS} make it float. */
    private const int MAX_CORRECTIONS = 3;
    /** A window that has not changed at all this long after being asked is asked again. */
    private const int64 UNANSWERED_RETRY_MS = 1000;
    private const int64 CORRECTION_WINDOW_MS = 500;
    /** How much smaller than its slot a window may end up and still count as having resized in steps. */
    private const int MAX_INCREMENT = 64;

    public Meta.Display display { get; construct; }
    public TilingSettings settings { get; construct; }

    /** While true (overview open) the layout is kept up to date but windows are not moved. */
    public bool suspended { get; set; default = false; }

    /** Emitted after windows have been moved to their places. */
    public signal void relaid_out ();

    public signal void enabled_changed (Meta.Workspace workspace);

    private const uint SLIDE_DURATION_MS = 180;
    private const int SLIDE_MAX_DISTANCE = 1500;

    private class Tracked {
        public Meta.Window window;
        /** The rectangle the layout wants for this window. */
        public Rect requested;
        /** The rectangle we last asked the window to take. */
        public Rect asked;
        public bool has_asked = false;
        /** True from asking until the window has been seen to answer. */
        public bool pending = false;
        /** True once the window has changed size since the last time we asked. */
        public bool answered = false;
        /** When we last asked, in monotonic milliseconds. */
        public int64 asked_at = 0;
        public int min_width = 0;
        public int min_height = 0;
        /** Waiting for the window to move so it can slide there; disconnected if it never does. */
        public ulong slide_handler = 0;

        private int64[] corrections = {};

        public Tracked (Meta.Window window) {
            this.window = window;
        }

        /** Records a correction; returns true once there have been too many in a short time. */
        public bool register_correction (int64 now_ms) {
            int64[] recent = {};
            foreach (var time in corrections) {
                if (now_ms - time <= CORRECTION_WINDOW_MS) {
                    recent += time;
                }
            }
            recent += now_ms;
            corrections = (owned) recent;
            return corrections.length >= MAX_CORRECTIONS;
        }
    }

    private class WorkspaceState {
        public Meta.Workspace workspace;
        public bool enabled;
        public Gee.HashMap<int, TileLayout> layouts = new Gee.HashMap<int, TileLayout> ();
        public unowned Meta.Window? last_focused = null;

        public WorkspaceState (Meta.Workspace workspace, bool enabled) {
            this.workspace = workspace;
            this.enabled = enabled;
        }
    }

    private Gee.HashMap<Meta.Workspace, WorkspaceState> states = new Gee.HashMap<Meta.Workspace, WorkspaceState> ();
    private Gee.HashMap<Meta.Window, Tracked> tracked = new Gee.HashMap<Meta.Window, Tracked> ();
    private Gee.HashSet<Meta.Window> floating = new Gee.HashSet<Meta.Window> ();
    private Gee.HashSet<Meta.Window> connected = new Gee.HashSet<Meta.Window> ();
    private unowned Meta.Window? grabbing = null;
    private Meta.GrabOp grab_op = Meta.GrabOp.NONE;
    private Clutter.Actor? preview = null;
    private uint64 preview_target = 0;
    private DropZone preview_zone = DropZone.SWAP;
    private Clutter.Actor? hint = null;
    private unowned Meta.Window? hinted = null;

    private uint relayout_later_id = 0;
    private uint verify_source = 0;
    private bool dirty = false;

    public TilingManager (Meta.Display display, TilingSettings settings) {
        Object (display: display, settings: settings);
    }

    construct {
        display.window_created.connect (on_window_created);
        display.window_entered_monitor.connect (() => queue_relayout ());
        display.window_left_monitor.connect (() => queue_relayout ());
        display.workareas_changed.connect (() => queue_relayout ());
        display.notify["focus-window"].connect (on_focus_changed);
        display.get_workspace_manager ().workspace_removed.connect (() => prune_workspaces ());
#if HAS_MUTTER51
        display.grab_op_begin.connect ((window, op, sprite) => begin_drag (window, op));
#else
        display.grab_op_begin.connect ((window, op) => begin_drag (window, op));
#endif
        display.grab_op_end.connect (() => on_grab_end ());
        settings.notify["gap"].connect (() => queue_relayout ());
        settings.notify["active-hint"].connect (update_hint);
        settings.notify["float-app-ids"].connect (() => queue_relayout ());
        // A game's window is left alone while GameMode has it registered, and tiled again when the game exits
        GameMode.get_default ().games_changed.connect (() => queue_relayout ());
        notify["suspended"].connect (() => {
            update_hint ();
            if (!suspended && dirty) {
                queue_relayout ();
            }
        });

        foreach (unowned var window in display.list_all_windows ()) {
            connect_window (window);
        }
    }

    ~TilingManager () {
        if (verify_source != 0) {
            Source.remove (verify_source);
        }
    }

    /*
     * Public API
     */

    public bool is_enabled (Meta.Workspace workspace) {
        return get_state (workspace).enabled;
    }

    public void set_enabled (Meta.Workspace workspace, bool enabled) {
        var state = get_state (workspace);
        if (state.enabled == enabled) {
            return;
        }

        state.enabled = enabled;
        if (!enabled) {
            foreach (var layout in state.layouts.values) {
                foreach (var id in layout.windows ()) {
                    var window = window_for (id);
                    if (window != null) {
                        tracked.unset (window);
                    }
                }
            }
            state.layouts.clear ();
        }

        enabled_changed (workspace);
        queue_relayout ();
    }

    public void toggle (Meta.Workspace workspace) {
        set_enabled (workspace, !is_enabled (workspace));
    }

    /** True if the window is in a layout at the moment. */
    public bool is_tiled (Meta.Window window) {
        return find_layout (window) != null;
    }

    /** Takes a window out of tiling, or puts it back. */
    public void toggle_floating (Meta.Window window) {
        if (floating.contains (window)) {
            floating.remove (window);
        } else {
            floating.add (window);
        }

        queue_relayout ();
    }

    public bool is_floated (Meta.Window window) {
        return floating.contains (window);
    }

    /** Flips the split the window sits in between side by side and one above the other. */
    public bool flip (Meta.Window window) {
        var layout = find_layout (window);
        if (layout == null || !layout.flip (window.get_id ())) {
            return false;
        }

        queue_relayout ();
        return true;
    }

    /** How many windows share this window's slot (1 when it is not in a stack or not tiled). */
    public int stack_size (Meta.Window window) {
        var layout = find_layout (window);
        return layout != null ? layout.stack_size (window.get_id ()) : 1;
    }

    /** True if the window is the one showing in its stack, or is not stacked. */
    public bool is_active_in_stack (Meta.Window window) {
        var layout = find_layout (window);
        if (layout == null) {
            return true;
        }

        foreach (var placement in layout.solve ()) {
            if (placement.id == window.get_id ()) {
                return placement.visible;
            }
        }

        return true;
    }

    /** Stacks the window with its neighbour, or takes it out of its stack if it is in one. */
    public bool toggle_stack (Meta.Window window) {
        var layout = find_layout (window);
        if (layout == null) {
            return false;
        }

        bool changed;
        if (layout.stack_size (window.get_id ()) > 1) {
            changed = layout.unstack (window.get_id ());
        } else {
            changed = stack_onto_neighbor (layout, window);
        }

        if (changed) {
            queue_relayout ();
        }
        return changed;
    }

    /** Shows the next (or previous) tab of the window's stack and focuses it. */
    public bool cycle_stack (Meta.Window window, int delta) {
        var layout = find_layout (window);
        if (layout == null || layout.stack_size (window.get_id ()) < 2) {
            return false;
        }

        var id = layout.cycle_stack (window.get_id (), delta);
        var target = window_for (id) ?? find_window (window.get_workspace (), id);
        if (target == null) {
            return false;
        }

        queue_relayout ();
        target.activate (display.get_current_time ());
        return true;
    }

    /** Focuses the tiled window next to this one in the given direction, crossing to the next monitor if needed. */
    public bool focus_direction (Meta.Window window, Direction direction) {
        var layout = find_layout (window);
        if (layout == null) {
            return false;
        }

        var id = layout.neighbor (window.get_id (), direction);
        Meta.Window? target = id != 0 ? window_for (id) ?? find_window (window.get_workspace (), id) : null;

        if (target == null) {
            var other = layout_on_neighbor_monitor (window, direction);
            if (other != null) {
                var state = states.get (window.get_workspace ());
                var remembered = state.last_focused;
                if (remembered != null && other.contains (remembered.get_id ())) {
                    target = remembered;
                } else {
                    var windows = other.windows ();
                    target = windows.length > 0 ? find_window (window.get_workspace (), windows[0]) : null;
                }
            }
        }

        if (target == null) {
            return false;
        }

        target.activate (display.get_current_time ());
        return true;
    }

    /** Swaps the window with its neighbour in the given direction, or sends it to the next monitor. */
    public bool move_direction (Meta.Window window, Direction direction) {
        var layout = find_layout (window);
        if (layout == null) {
            return false;
        }

        var id = layout.neighbor (window.get_id (), direction);
        if (id != 0 && layout.swap (window.get_id (), id)) {
            queue_relayout ();
            return true;
        }

        var monitor = neighbor_monitor (Utils.get_window_monitor (window), direction);
        if (monitor < 0) {
            return false;
        }

        // The window leaves this layout when its monitor changes and is added to the other one
        window.move_to_monitor (monitor);
        queue_relayout ();
        return true;
    }

    /**
     * Moves the edge of the window's slot in the given direction outwards; where there is no edge that way, the
     * opposite edge moves inwards, so the same key still does something at the edge of the screen.
     */
    public bool resize_direction (Meta.Window window, Direction direction, int step = 48) {
        var layout = find_layout (window);
        if (layout == null) {
            return false;
        }

        var opposite = direction == Direction.LEFT ? Direction.RIGHT : direction == Direction.RIGHT ? Direction.LEFT
            : direction == Direction.UP ? Direction.DOWN : Direction.UP;

        if (layout.resize (window.get_id (), direction, step) || layout.resize (window.get_id (), opposite, -step)) {
            queue_relayout ();
            return true;
        }

        return false;
    }

    private int neighbor_monitor (int monitor, Direction direction) {
        Meta.DisplayDirection dir;
        switch (direction) {
            case LEFT: dir = Meta.DisplayDirection.LEFT; break;
            case RIGHT: dir = Meta.DisplayDirection.RIGHT; break;
            case UP: dir = Meta.DisplayDirection.UP; break;
            default: dir = Meta.DisplayDirection.DOWN; break;
        }

        return display.get_monitor_neighbor_index (monitor, dir);
    }

    private TileLayout? layout_on_neighbor_monitor (Meta.Window window, Direction direction) {
        var monitor = neighbor_monitor (Utils.get_window_monitor (window), direction);
        var state = states.get (window.get_workspace ());
        return monitor >= 0 && state != null ? state.layouts.get (monitor) : null;
    }

    /** The slot the layout has for a window, if it is tiled. */
    public Rect? slot_of (Meta.Window window) {
        var layout = find_layout (window);
        return layout != null ? layout.rect_of (window.get_id ()) : null;
    }

    /*
     * Events
     */

    private void on_window_created (Meta.Window window) {
        connect_window (window);
        queue_relayout ();
    }

    private void connect_window (Meta.Window window) {
        if (!connected.add (window)) {
            return;
        }

        // The lambdas must not hold a strong reference to the window they are connected to
        unowned var weak_window = window;
        window.unmanaged.connect (() => on_unmanaged (weak_window));
        window.workspace_changed.connect (() => queue_relayout ());
        window.shown.connect (() => queue_relayout ());
        window.size_changed.connect (() => {
            var entry = tracked.get (weak_window);
            if (entry != null) {
                entry.answered = true;
            }
            schedule_verify ();
            if (weak_window == display.focus_window) {
                update_hint ();
            }
        });
        window.position_changed.connect (() => {
            schedule_verify ();
            if (weak_window == display.focus_window) {
                update_hint ();
            }
        });

        foreach (var property in new string[] {
            "fullscreen", "minimized", "maximized-horizontally", "maximized-vertically",
            "on-all-workspaces", "skip-taskbar", "window-type"
        }) {
            window.notify[property].connect (() => queue_relayout ());
        }
    }

    private void on_unmanaged (Meta.Window window) {
        connected.remove (window);
        tracked.unset (window);
        floating.remove (window);

        foreach (var state in states.values) {
            if (state.last_focused == window) {
                state.last_focused = null;
            }
        }

        if (grabbing == window) {
            grabbing = null;
        }

        if (hinted == window) {
            hide_hint ();
        }

        queue_relayout ();
    }

    private void on_focus_changed () {
        unowned var window = display.focus_window;
        if (window == null || !is_tiled (window)) {
            update_hint ();
            return;
        }

        var workspace = window.get_workspace ();
        if (workspace != null) {
            get_state (workspace).last_focused = window;
        }

        update_hint ();

        // Focusing a hidden tab (Alt+Tab, a notification) brings it to the front of its stack
        var layout = find_layout (window);
        if (layout != null && layout.stack_size (window.get_id ()) > 1 && layout.set_active (window.get_id ())) {
            queue_relayout ();
        }
    }

    /** A hand drag starts: until it ends the window is left alone. */
    public void begin_drag (Meta.Window window, Meta.GrabOp op) {
        grabbing = window;
        grab_op = op;
        update_hint ();

        if (is_tiled (window) && is_move (op)) {
            window.position_changed.connect (update_preview);
        }
    }

    private void on_grab_end () {
        var window = grabbing;
        var op = grab_op;
        if (window == null) {
            queue_relayout ();
            return;
        }

        var target = preview_target != 0 ? window_for (preview_target) ?? find_window (window.get_workspace (), preview_target) : null;
        var zone = preview_zone;
        finish_drag (window, op, target, zone);
    }

    /**
     * What a drag by hand ends in. Moving a tiled window onto another tile swaps them, and dragging an edge moves the
     * split next to it; either way the layout then puts every window in its slot, so a window that was only dragged
     * a little, or dropped nowhere, goes back.
     */
    public void finish_drag (Meta.Window window, Meta.GrabOp op, Meta.Window? over, DropZone zone = DropZone.SWAP) {
        window.position_changed.disconnect (update_preview);
        hide_preview ();
        grabbing = null;
        grab_op = Meta.GrabOp.NONE;

        var layout = find_layout (window);
        if (layout == null) {
            queue_relayout ();
            return;
        }

        if (is_move (op)) {
            drop (window, layout, over != null ? over.get_id () : 0, zone);
        } else if (is_resize (op)) {
            apply_manual_resize (window, layout, op);
        }

        queue_relayout ();
    }

    private static bool is_move (Meta.GrabOp op) {
        return op == Meta.GrabOp.MOVING || op == Meta.GrabOp.MOVING_UNCONSTRAINED;
    }

    private static bool is_resize (Meta.GrabOp op) {
        return op == Meta.GrabOp.RESIZING_NW || op == Meta.GrabOp.RESIZING_N || op == Meta.GrabOp.RESIZING_NE
            || op == Meta.GrabOp.RESIZING_E || op == Meta.GrabOp.RESIZING_SW || op == Meta.GrabOp.RESIZING_S
            || op == Meta.GrabOp.RESIZING_SE || op == Meta.GrabOp.RESIZING_W;
    }

    /** The window the pointer is over in the dragged window's layout, or 0 for none or for itself. */
    private uint64 target_under_pointer (Meta.Window window, TileLayout layout) {
        Graphene.Point pointer;
        display.get_compositor ().get_backend ().get_cursor_tracker ().get_pointer (out pointer, null);

        var target = layout.window_at ((int) pointer.x, (int) pointer.y);
        return target != window.get_id () ? target : 0;
    }

    private void update_preview () {
        var window = grabbing;
        var layout = window != null ? find_layout (window) : null;
        if (layout == null) {
            hide_preview ();
            return;
        }

        var target = target_under_pointer (window, layout);
        if (target == 0) {
            hide_preview ();
            return;
        }

        var slot = layout.rect_of (target);
        if (slot == null) {
            hide_preview ();
            return;
        }

        Graphene.Point pointer;
        display.get_compositor ().get_backend ().get_cursor_tracker ().get_pointer (out pointer, null);
        var zone = DropZone.at (slot, (int) pointer.x, (int) pointer.y);
        var shown = zone.half (slot);

        preview_target = target;
        preview_zone = zone;
        if (preview == null) {
            preview = new Clutter.Actor () {
                background_color = { 53, 132, 228, 90 },
                opacity = 0
            };
            display.get_compositor ().get_top_window_group ().add_child (preview);
            fade (preview, 255);
        }

        preview.set_position (shown.x, shown.y);
        preview.set_size (shown.width, shown.height);
    }

    private void hide_preview () {
        preview_target = 0;
        preview_zone = DropZone.SWAP;
        if (preview != null) {
            preview.get_parent ().remove_child (preview);
            preview = null;
        }
    }

    /** Dropping on the middle of another tile swaps them; dropping near its edge splits that side. */
    private void drop (Meta.Window window, TileLayout layout, uint64 target, DropZone zone) {
        if (target == 0) {
            // Dropped anywhere else it goes back to its slot (a drop on another monitor changes layout when the
            // window's monitor changes, which reconcile handles)
            return;
        }

        switch (zone) {
            case LEFT: layout.move_beside (window.get_id (), target, Direction.LEFT); break;
            case RIGHT: layout.move_beside (window.get_id (), target, Direction.RIGHT); break;
            case UP: layout.move_beside (window.get_id (), target, Direction.UP); break;
            case DOWN: layout.move_beside (window.get_id (), target, Direction.DOWN); break;
            default: layout.swap (window.get_id (), target); break;
        }
    }

    /** Edge dragging: whatever edges were moved by hand become moves of the splits next to them. */
    private void apply_manual_resize (Meta.Window window, TileLayout layout, Meta.GrabOp op) {
        var slot = layout.rect_of (window.get_id ());
        if (slot == null) {
            return;
        }

        var frame = window.get_frame_rect ();
        bool west = op == Meta.GrabOp.RESIZING_W || op == Meta.GrabOp.RESIZING_NW || op == Meta.GrabOp.RESIZING_SW;
        bool east = op == Meta.GrabOp.RESIZING_E || op == Meta.GrabOp.RESIZING_NE || op == Meta.GrabOp.RESIZING_SE;
        bool north = op == Meta.GrabOp.RESIZING_N || op == Meta.GrabOp.RESIZING_NW || op == Meta.GrabOp.RESIZING_NE;
        bool south = op == Meta.GrabOp.RESIZING_S || op == Meta.GrabOp.RESIZING_SW || op == Meta.GrabOp.RESIZING_SE;

        // A positive amount grows the window towards that edge
        if (west) {
            layout.resize (window.get_id (), Direction.LEFT, slot.x - frame.x);
        }
        if (east) {
            layout.resize (window.get_id (), Direction.RIGHT, frame.x + frame.width - slot.right);
        }
        if (north) {
            layout.resize (window.get_id (), Direction.UP, slot.y - frame.y);
        }
        if (south) {
            layout.resize (window.get_id (), Direction.DOWN, frame.y + frame.height - slot.bottom);
        }
    }

    private void prune_workspaces () {
        var gone = new Gee.ArrayList<Meta.Workspace> ();
        var manager = display.get_workspace_manager ();
        foreach (var workspace in states.keys) {
            // A removed workspace cannot be asked for its index
            if (manager.get_workspaces ().index (workspace) < 0) {
                gone.add (workspace);
            }
        }

        foreach (var workspace in gone) {
            states.unset (workspace);
        }
    }

    /*
     * Relayout
     */

    private WorkspaceState get_state (Meta.Workspace workspace) {
        var state = states.get (workspace);
        if (state == null) {
            state = new WorkspaceState (workspace, settings.default_enabled);
            states.set (workspace, state);
        }
        return state;
    }

    private void queue_relayout () {
        dirty = true;
        if (suspended || relayout_later_id != 0) {
            return;
        }

        unowned var laters = display.get_compositor ().get_laters ();
        relayout_later_id = laters.add (Meta.LaterType.BEFORE_REDRAW, () => {
            relayout_later_id = 0;
            relayout ();
            return Source.REMOVE;
        });
    }

    private void relayout () {
        if (suspended) {
            return;
        }

        dirty = false;

        // Tiling gets switched on for workspaces lazily, so make sure every workspace has a state
        foreach (unowned var workspace in display.get_workspace_manager ().get_workspaces ()) {
            get_state (workspace);
        }

        foreach (var state in states.values) {
            if (state.enabled) {
                reconcile (state);
                apply (state);
            }
        }

        relaid_out ();
        update_hint ();
    }

    /** Makes the layouts hold exactly the windows that should be tiled now. */
    private void reconcile (WorkspaceState state) {
        var desired = new Gee.HashMap<int, Gee.ArrayList<Meta.Window>> ();

        foreach (unowned var window in state.workspace.list_windows ()) {
            if (!is_tileable (window)) {
                continue;
            }

            int monitor = Utils.get_window_monitor (window);
            if (!desired.has_key (monitor)) {
                desired.set (monitor, new Gee.ArrayList<Meta.Window> ());
            }
            desired.get (monitor).add (window);
        }

        // Take out what has gone or moved to another monitor
        var empty = new Gee.ArrayList<int> ();
        foreach (var entry in state.layouts.entries) {
            var layout = entry.value;
            foreach (var id in layout.windows ()) {
                var window = window_for (id) ?? find_window (state.workspace, id);
                if (window == null || !desired.has_key (entry.key) || !desired.get (entry.key).contains (window)) {
                    layout.remove (id);
                    if (window != null) {
                        tracked.unset (window);
                    }
                }
            }

            if (layout.is_empty ()) {
                empty.add (entry.key);
            }
        }

        foreach (var monitor in empty) {
            state.layouts.unset (monitor);
        }

        // Add what is new, oldest window first so that the result does not depend on event order
        foreach (var entry in desired.entries) {
            var windows = entry.value;
            windows.sort ((a, b) => {
                var id_a = a.get_id ();
                var id_b = b.get_id ();
                return id_a < id_b ? -1 : (id_a > id_b ? 1 : 0);
            });

            uint64 previous = 0;
            foreach (var window in windows) {
                var layout = state.layouts.get (entry.key);
                if (layout != null && layout.contains (window.get_id ())) {
                    previous = window.get_id ();
                    continue;
                }

                if (layout == null) {
                    layout = new TileLayout (Rect (0, 0, 0, 0), settings.gap);
                    state.layouts.set (entry.key, layout);
                }

                insert (state, layout, entry.key, window, previous);
                if (layout.contains (window.get_id ())) {
                    previous = window.get_id ();
                }
            }
        }
    }

    private void insert (WorkspaceState state, TileLayout layout, int monitor, Meta.Window window, uint64 previous) {
        var work_area = state.workspace.get_work_area_for_monitor (monitor);
        layout.area = Rect (work_area.x, work_area.y, work_area.width, work_area.height);
        layout.gap = settings.gap;

        var entry = tracked.get (window);
        if (entry == null) {
            entry = new Tracked (window);
            tracked.set (window, entry);
        }
        layout.set_min_size (window.get_id (), entry.min_width, entry.min_height);

        // Next to the window that was focused last; failing that, next to the one added just before this
        uint64 near = previous;
        if (state.last_focused != null && layout.contains (state.last_focused.get_id ())) {
            near = state.last_focused.get_id ();
        }

        // A window that cannot fit next to the others is stacked onto its neighbour by the layout
        layout.insert (window.get_id (), near);
    }

    /** Moves the windows to their slots. */
    private void apply (WorkspaceState state) {
        foreach (var entry in state.layouts.entries) {
            var layout = entry.value;
            var work_area = state.workspace.get_work_area_for_monitor (entry.key);
            layout.gap = settings.gap;
            layout.area = Rect (work_area.x, work_area.y, work_area.width, work_area.height);

            foreach (var placement in layout.solve ()) {
                var window = window_for (placement.id) ?? find_window (state.workspace, placement.id);
                if (window == null || window == grabbing) {
                    continue;
                }

                // Every member of a stack gets the stack's rectangle; only the active one is on top
                request (window, placement.rect);
                if (layout.stack_size (placement.id) > 1 && window.showing_on_its_workspace ()) {
                    if (placement.visible) {
                        window.raise ();
                    } else {
                        window.lower ();
                    }
                }
            }
        }

        schedule_verify ();
    }

    private void request (Meta.Window window, Rect slot) {
        var entry = tracked.get (window);
        if (entry == null) {
            entry = new Tracked (window);
            tracked.set (window, entry);
        }
        entry.requested = slot;

        var frame = window.get_frame_rect ();
        if (close_to (frame, slot)) {
            entry.pending = false;
            return;
        }

        // The window already answered this exact request with something a little smaller (a terminal that resizes
        // in character cells): leave it be instead of asking again and again. A window that has not changed has
        // been ignored (for example before it was shown), and one that is far smaller than its slot has not
        // answered the request either, so both are asked again.
        if (entry.has_asked && entry.answered && entry.asked.equal (slot) && almost_fills (frame, slot)) {
            entry.pending = false;
            return;
        }

        entry.asked = slot;
        entry.has_asked = true;
        entry.answered = false;
        entry.asked_at = GLib.get_monotonic_time () / 1000;
        entry.pending = true;

        // A window that was already placed slides to its new slot instead of jumping. A new window just appears.
        if (entry.slide_handler != 0) {
            window.disconnect (entry.slide_handler);
            entry.slide_handler = 0;
        }
        if (slides_enabled () && window.showing_on_its_workspace ()) {
            var from = frame;
            entry.slide_handler = window.position_changed.connect (() => {
                window.disconnect (entry.slide_handler);
                entry.slide_handler = 0;
                slide (window, from);
            });
        }

        window.move_resize_frame (false, slot.x, slot.y, slot.width, slot.height);
    }

    private bool slides_enabled () {
        return !suspended && !Gala.Utils.should_reduce_motion () && !GameMode.get_default ().active;
    }

    /** Starts a window's picture where it was and eases it to where the window now is. */
    private void slide (Meta.Window window, Mtk.Rectangle from) {
        var actor = window.get_compositor_private () as Clutter.Actor;
        if (actor == null) {
            return;
        }

        var to = window.get_frame_rect ();
        var dx = from.x - to.x;
        var dy = from.y - to.y;

        // Across a monitor or workspace is a jump, not a slide
        if ((dx == 0 && dy == 0) || dx.abs () > SLIDE_MAX_DISTANCE || dy.abs () > SLIDE_MAX_DISTANCE) {
            return;
        }

        actor.remove_transition ("translation-x");
        actor.remove_transition ("translation-y");
        actor.translation_x = dx;
        actor.translation_y = dy;

        actor.save_easing_state ();
        actor.set_easing_duration (SLIDE_DURATION_MS);
        actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_CUBIC);
        actor.translation_x = 0;
        actor.translation_y = 0;
        actor.restore_easing_state ();
    }

    /*
     * The state machine for windows that don't take the size they are given
     */

    private void schedule_verify () {
        if (verify_source != 0) {
            return;
        }

        verify_source = Timeout.add (VERIFY_DELAY_MS, () => {
            verify_source = 0;
            verify ();
            return Source.REMOVE;
        });
    }

    private void verify () {
        bool relayout_needed = false;
        bool still_waiting = false;
        int64 now = GLib.get_monotonic_time () / 1000;

        // float_window changes the map, so walk a copy
        var entries = new Gee.ArrayList<Tracked> ();
        entries.add_all (tracked.values);

        foreach (var entry in entries) {
            if (!entry.pending || entry.window == grabbing) {
                continue;
            }

            var window = entry.window;
            var frame = window.get_frame_rect ();
            var slot = entry.requested;
            bool learned = false;

            if (close_to (frame, slot) || (fits_in (frame, slot) && positioned (frame, slot))) {
                entry.pending = false;
                continue;
            }

            bool bigger = frame.width > slot.width + TOLERANCE || frame.height > slot.height + TOLERANCE;

            // Bigger than the slot only means refused once the window has had its say. Right after asking it is
            // still at its old size, and taking that for its minimum would shrink the layout for no reason.
            if (bigger && !entry.answered && now - entry.asked_at <= UNANSWERED_RETRY_MS) {
                still_waiting = true;
                continue;
            }

            if (bigger) {
                // Refused: the window is bigger than its slot, so that must be its smallest size
                // Only the dimension that was refused tells us anything about the minimum
                int old_min_width = entry.min_width;
                int old_min_height = entry.min_height;
                if (frame.width > slot.width + TOLERANCE) {
                    entry.min_width = int.max (entry.min_width, frame.width);
                }
                if (frame.height > slot.height + TOLERANCE) {
                    entry.min_height = int.max (entry.min_height, frame.height);
                }
                entry.pending = false;
                learned = entry.min_width != old_min_width || entry.min_height != old_min_height;

                var layout = find_layout (window);
                if (layout != null) {
                    layout.set_min_size (window.get_id (), entry.min_width, entry.min_height);
                    layout.solve ();
                    if (!make_fit (layout, window)) {
                        float_window (window, "does not fit");
                        relayout_needed = true;
                        continue;
                    }
                }
            }

            // Learning a new minimum size is progress, not resistance: the layout is solved again with it
            if (learned) {
                entry.has_asked = false;
                relayout_needed = true;
                continue;
            }

            // A window that has not changed at all has not refused anything, it just has not got to it yet
            // (a client that is still starting up, for example). Waiting is not resisting: ask again later, and
            // do not count it against the window.
            if (!bigger && !entry.answered) {
                if (now - entry.asked_at > UNANSWERED_RETRY_MS) {
                    entry.has_asked = false;
                    relayout_needed = true;
                } else {
                    still_waiting = true;
                }
                continue;
            }

            if (entry.register_correction (now)) {
                float_window (window, "keeps resisting");
                relayout_needed = true;
                continue;
            }

            // Ask again, once
            entry.has_asked = false;
            relayout_needed = true;
        }

        if (relayout_needed) {
            queue_relayout ();
        }

        // Look again soon for windows that have not answered yet
        if (still_waiting) {
            schedule_verify ();
        }
    }

    /**
     * Puts the window in the stack of the first neighbour it has. Done once for a manual stack request. Used to
     * make things fit, it goes on until the minimum sizes fit or there is nobody left to stack with.
     */
    private bool stack_onto_neighbor (TileLayout layout, Meta.Window window) {
        var id = window.get_id ();
        foreach (var direction in new Direction[] { Direction.LEFT, Direction.RIGHT, Direction.UP, Direction.DOWN }) {
            if (layout.neighbor (id, direction) != 0 && layout.stack_with (id, direction)) {
                return true;
            }
        }

        return false;
    }

    /** Stacks windows together until the minimum sizes fit. False if they do not fit even in one stack. */
    private bool make_fit (TileLayout layout, Meta.Window window) {
        layout.solve ();
        for (int attempts = layout.count (); layout.overflow; attempts--) {
            if (attempts <= 0 || !stack_onto_neighbor (layout, window)) {
                return false;
            }
            layout.solve ();
        }

        return true;
    }

    private void float_window (Meta.Window window, string reason) {
        debug ("Tiling: floating %s (%s)", window.title ?? "window", reason);
        floating.add (window);
        tracked.unset (window);
    }

    /*
     * Which windows tile
     */

    private bool is_tileable (Meta.Window window) {
        if (window.get_window_type () != Meta.WindowType.NORMAL
            || window.is_override_redirect ()
            || window.is_attached_dialog ()
            || window.get_transient_for () != null) {
            return false;
        }

        if (!window.allows_resize () || !window.allows_move ()) {
            return false;
        }

        // Not on a monitor yet (still mapping): there is no work area to tile in, and a layout with no room
        // would stack everything. The window is picked up when it enters a monitor.
        if (window.get_monitor () < 0 || window.get_workspace () == null) {
            return false;
        }

        if (window.fullscreen || window.minimized
            || window.maximized_horizontally || window.maximized_vertically) {
            return false;
        }

        if (window.on_all_workspaces || window.skip_taskbar || floating.contains (window)) {
            return false;
        }

        return !is_float_listed (window) && !GameMode.get_default ().is_game_process ((int) window.get_pid ());
    }

    private bool is_float_listed (Meta.Window window) {
        foreach (var id in settings.float_app_ids) {
            if (id == window.get_gtk_application_id () || id == window.get_sandboxed_app_id ()
                || id == window.get_wm_class ()) {
                return true;
            }
        }

        return false;
    }

    /*
     * Helpers
     */

    /** Fades an overlay to an opacity, or sets it at once when the user wants less motion. */
    private void fade (Clutter.Actor actor, uint8 opacity) {
        if (Gala.Utils.should_reduce_motion ()) {
            actor.opacity = opacity;
            return;
        }

        actor.save_easing_state ();
        actor.set_easing_duration (150);
        actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_CUBIC);
        actor.opacity = opacity;
        actor.restore_easing_state ();
    }

    /** Draws a frame around the focused tiled window, or removes it when there is none. */
    private void update_hint () {
        unowned var window = display.focus_window;
        // Under Tokyo the focused window has its accent border already, tiled or not
        if (window == null || !settings.active_hint || suspended || grabbing != null || !is_tiled (window)
            || Drawing.StyleManager.get_instance ().theme == TOKYO) {
            hide_hint ();
            return;
        }

        var frame = window.get_frame_rect ();

        const int THICKNESS = 2;
        if (hint == null) {
            hint = new Clutter.Actor () { opacity = 0 };
            for (int i = 0; i < 4; i++) {
                hint.add_child (new Clutter.Actor () { background_color = { 53, 132, 228, 255 } });
            }
            display.get_compositor ().get_top_window_group ().add_child (hint);
        }

        if (hinted != window) {
            hint.opacity = 0;
        }
        hinted = window;

        // Outside the window when the gap leaves room for it, inside otherwise
        int out = settings.gap >= THICKNESS ? THICKNESS : 0;
        int x = frame.x - out;
        int y = frame.y - out;
        int w = frame.width + 2 * out;
        int h = frame.height + 2 * out;

        unowned var top = hint.get_first_child ();
        top.set_position (x, y);
        top.set_size (w, THICKNESS);
        unowned var bottom = top.get_next_sibling ();
        bottom.set_position (x, y + h - THICKNESS);
        bottom.set_size (w, THICKNESS);
        unowned var left = bottom.get_next_sibling ();
        left.set_position (x, y + THICKNESS);
        left.set_size (THICKNESS, h - 2 * THICKNESS);
        unowned var right = left.get_next_sibling ();
        right.set_position (x + w - THICKNESS, y + THICKNESS);
        right.set_size (THICKNESS, h - 2 * THICKNESS);

        fade (hint, 255);
    }

    private void hide_hint () {
        hinted = null;
        if (hint != null) {
            hint.get_parent ().remove_child (hint);
            hint = null;
        }
    }

    private TileLayout? find_layout (Meta.Window window) {
        var workspace = window.get_workspace ();
        if (workspace == null) {
            return null;
        }

        var state = states.get (workspace);
        if (state == null) {
            return null;
        }

        foreach (var layout in state.layouts.values) {
            if (layout.contains (window.get_id ())) {
                return layout;
            }
        }

        return null;
    }

    private Meta.Window? window_for (uint64 id) {
        foreach (var window in tracked.keys) {
            if (window.get_id () == id) {
                return window;
            }
        }

        return null;
    }

    private Meta.Window? find_window (Meta.Workspace workspace, uint64 id) {
        foreach (unowned var window in workspace.list_windows ()) {
            if (window.get_id () == id) {
                return window;
            }
        }

        return null;
    }

    private static bool close_to (Mtk.Rectangle frame, Rect slot) {
        return (frame.x - slot.x).abs () <= TOLERANCE && (frame.y - slot.y).abs () <= TOLERANCE
            && (frame.width - slot.width).abs () <= TOLERANCE && (frame.height - slot.height).abs () <= TOLERANCE;
    }

    /** No bigger than the slot (within tolerance): a smaller window is fine, a bigger one is a refusal. */
    private static bool fits_in (Mtk.Rectangle frame, Rect slot) {
        return frame.width <= slot.width + TOLERANCE && frame.height <= slot.height + TOLERANCE;
    }

    /** Within one resize step of the slot: no bigger, and not much smaller. */
    private static bool almost_fills (Mtk.Rectangle frame, Rect slot) {
        return fits_in (frame, slot) && slot.width - frame.width <= MAX_INCREMENT
            && slot.height - frame.height <= MAX_INCREMENT && positioned (frame, slot);
    }

    private static bool positioned (Mtk.Rectangle frame, Rect slot) {
        return (frame.x - slot.x).abs () <= TOLERANCE && (frame.y - slot.y).abs () <= TOLERANCE;
    }
}
