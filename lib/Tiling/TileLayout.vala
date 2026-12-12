/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream (oculus/tiling): not for elementary upstream.
 * Removal condition: elementary ships its own auto-tiling in Gala.
 */

/**
 * Layout engine for auto-tiling: a binary split tree that turns a set of window ids and an area into
 * rectangles. It has no dependency on Mutter or Clutter, so it is tested without a compositor
 * (see tests/tiling). See docs/adr/0018-gala-auto-tiling.md.
 *
 * A fork holds two children, an orientation and a ratio. A leaf holds one window, or a stack (tab group)
 * of windows that share one slot, of which one is active. All arithmetic is in integer logical pixels:
 * the remainder of a split goes to the second child, and a window's minimum size can clamp a ratio at
 * solve time without changing the stored ratio, so the ratio comes back when the constraint goes away.
 */
namespace Gala.Tiling {
    public enum Orientation {
        /** Children side by side, split by a vertical line. */
        HORIZONTAL,
        /** Children one above the other, split by a horizontal line. */
        VERTICAL;

        public Orientation flipped () {
            return this == HORIZONTAL ? VERTICAL : HORIZONTAL;
        }
    }

    public enum Direction {
        LEFT,
        RIGHT,
        UP,
        DOWN;

        public Orientation axis () {
            return this == LEFT || this == RIGHT ? Orientation.HORIZONTAL : Orientation.VERTICAL;
        }
    }

    /** Where on a tile a window was dropped: the middle swaps, near an edge splits that side. */
    public enum DropZone {
        SWAP,
        LEFT,
        RIGHT,
        UP,
        DOWN;

        /** The outer quarter of each side is an edge zone; the nearest edge wins in the corners. */
        public static DropZone at (Rect rect, int x, int y) {
            double fx = rect.width > 0 ? (double) (x - rect.x) / rect.width : 0.5;
            double fy = rect.height > 0 ? (double) (y - rect.y) / rect.height : 0.5;

            double left = fx;
            double right = 1.0 - fx;
            double up = fy;
            double down = 1.0 - fy;

            double nearest = double.min (double.min (left, right), double.min (up, down));
            if (nearest >= 0.25) {
                return SWAP;
            }

            if (nearest == left) {
                return LEFT;
            } else if (nearest == right) {
                return RIGHT;
            } else if (nearest == up) {
                return UP;
            }
            return DOWN;
        }

        /** The half of `rect` that a window dropped in this zone would get. */
        public Rect half (Rect rect) {
            switch (this) {
                case LEFT: return Rect (rect.x, rect.y, rect.width / 2, rect.height);
                case RIGHT: return Rect (rect.x + rect.width / 2, rect.y, rect.width - rect.width / 2, rect.height);
                case UP: return Rect (rect.x, rect.y, rect.width, rect.height / 2);
                case DOWN: return Rect (rect.x, rect.y + rect.height / 2, rect.width, rect.height - rect.height / 2);
                default: return rect;
            }
        }
    }

    public enum InsertResult {
        /** The window is the first one and fills the area. */
        ROOT,
        /** The window split the target's slot. */
        SPLIT,
        /** The minimum sizes did not allow a split, so the window joined the target's stack. */
        STACKED
    }

    public struct Rect {
        public int x;
        public int y;
        public int width;
        public int height;

        public Rect (int x, int y, int width, int height) {
            this.x = x;
            this.y = y;
            this.width = width;
            this.height = height;
        }

        public int right { get { return x + width; } }
        public int bottom { get { return y + height; } }

        public bool equal (Rect other) {
            return x == other.x && y == other.y && width == other.width && height == other.height;
        }
    }

    public struct Placement {
        public uint64 id;
        public Rect rect;
        /** False for the members of a stack that are not the active one. They share the slot's rectangle. */
        public bool visible;
    }

    private class MinSize {
        public int width;
        public int height;

        public MinSize (int width, int height) {
            this.width = width;
            this.height = height;
        }
    }

    private abstract class Node {
        public unowned Fork? parent = null;
        /** The rectangle this node got at the last solve. */
        public Rect rect;
    }

    private class Leaf : Node {
        private uint64[] members = {};
        public int active = 0;

        public int length { get { return members.length; } }

        public uint64 get_id (int index) {
            return members[index];
        }

        public int index_of (uint64 id) {
            for (int i = 0; i < members.length; i++) {
                if (members[i] == id) {
                    return i;
                }
            }

            return -1;
        }

        public uint64 active_id () {
            return members[active];
        }

        public void append (uint64 id) {
            members += id;
        }

        public void set_id (int index, uint64 id) {
            members[index] = id;
        }

        public void remove_at (int index) {
            var rest = new uint64[members.length - 1];
            for (int i = 0, j = 0; i < members.length; i++) {
                if (i != index) {
                    rest[j++] = members[i];
                }
            }
            members = (owned) rest;

            // Removing the active tab leaves the next one active (or the last, if it was the last)
            if (active > index) {
                active--;
            }

            if (active >= members.length) {
                active = int.max (0, members.length - 1);
            }
        }
    }

    private class Fork : Node {
        public Orientation orientation;
        public double ratio = 0.5;
        public Node first;
        public Node second;

        public Fork (Orientation orientation, Node first, Node second) {
            this.orientation = orientation;
            this.first = first;
            this.second = second;
            first.parent = this;
            second.parent = this;
        }

        public void replace_child (Node old_child, Node new_child) {
            if (first == old_child) {
                first = new_child;
            } else {
                second = new_child;
            }
            new_child.parent = this;
        }

        public Node sibling_of (Node child) {
            return first == child ? second : first;
        }
    }

    public class TileLayout : Object {
        /** The area to tile into, normally a monitor's work area. */
        public Rect area { get; set; }

        /** Space between windows, and between windows and the edge of the area. */
        public int gap { get; set; default = 0; }

        /**
         * Set by the last solve: true when the minimum sizes did not fit, so some window got less
         * than it asked for.
         */
        public bool overflow { get; private set; default = false; }

        private Node? root = null;
        // Collected into while walking the tree (Vala can only append to arrays that are private fields)
        private Placement[] placements = {};
        private uint64[] collected = {};
        private HashTable<uint64?, MinSize> min_sizes = new HashTable<uint64?, MinSize> (int64_hash, int64_equal);

        public TileLayout (Rect area, int gap = 0) {
            Object (area: area, gap: gap);
        }

        public bool is_empty () {
            return root == null;
        }

        public bool contains (uint64 id) {
            return find_leaf (id) != null;
        }

        public int count () {
            return count_nodes (root);
        }

        /** The windows in the layout, in tree order. */
        public uint64[] windows () {
            collected = {};
            foreach (var leaf in all_leaves (root)) {
                for (int i = 0; i < leaf.length; i++) {
                    collected += leaf.get_id (i);
                }
            }
            return collected;
        }

        /**
         * Sets the smallest size a window can take. Call it before {@link insert} so that the layout can tell
         * whether the window fits. Passing 0 for both clears the constraint.
         */
        public void set_min_size (uint64 id, int width, int height) {
            if (width <= 0 && height <= 0) {
                min_sizes.remove (id);
            } else {
                min_sizes.insert (id, new MinSize (int.max (0, width), int.max (0, height)));
            }
        }

        /**
         * Adds a window. It splits the slot of `near` along that slot's longer side and goes second. With
         * no `near` (or one that isn't in the layout) it splits the first slot. If the minimum sizes don't
         * allow a split either way, it joins the target's stack instead.
         */
        public InsertResult insert (uint64 id, uint64 near = 0) {
            if (contains (id)) {
                return SPLIT;
            }

            var new_leaf = new Leaf ();
            new_leaf.append (id);

            if (root == null) {
                root = new_leaf;
                solve ();
                return ROOT;
            }

            var target = find_leaf (near) ?? first_leaf (root);
            solve ();
            var orientation = target.rect.width >= target.rect.height ? Orientation.HORIZONTAL : Orientation.VERTICAL;

            // Prefer splitting the longer side; if the minimum sizes don't allow it, try the other one
            foreach (var attempt in new Orientation[] { orientation, orientation.flipped () }) {
                var fork = wrap (target, new_leaf, attempt);
                solve ();

                if (!overflow) {
                    return SPLIT;
                }

                replace (fork, target);
            }

            // It does not fit next to the target either way: make it a tab of the target instead
            target.append (id);
            target.active = target.length - 1;
            solve ();
            return STACKED;
        }

        /** Removes a window. Its sibling takes the space. */
        public void remove (uint64 id) {
            var leaf = find_leaf (id);
            if (leaf == null) {
                return;
            }

            leaf.remove_at (leaf.index_of (id));
            min_sizes.remove (id);

            if (leaf.length == 0) {
                remove_leaf (leaf);
            }

            solve ();
        }

        /** The rectangle of every window. Stack members that are not active are `visible = false`. */
        public Placement[] solve () {
            overflow = false;
            placements = {};

            if (root == null) {
                return placements;
            }

            var inner = Rect (
                area.x + gap,
                area.y + gap,
                int.max (0, area.width - 2 * gap),
                int.max (0, area.height - 2 * gap)
            );

            var min = min_size (root);
            if (min.width > inner.width || min.height > inner.height) {
                overflow = true;
            }

            place (root, inner);
            return placements;
        }

        public Rect? rect_of (uint64 id) {
            solve ();
            var leaf = find_leaf (id);
            if (leaf == null) {
                return null;
            }

            return leaf.rect;
        }

        /** Exchanges the positions of two windows. */
        public bool swap (uint64 a, uint64 b) {
            var leaf_a = find_leaf (a);
            var leaf_b = find_leaf (b);
            if (leaf_a == null || leaf_b == null || a == b) {
                return false;
            }

            var index_a = leaf_a.index_of (a);
            var index_b = leaf_b.index_of (b);
            leaf_a.set_id (index_a, b);
            leaf_b.set_id (index_b, a);
            solve ();
            return true;
        }

        /** Flips the split that holds the window between side by side and one above the other. */
        public bool flip (uint64 id) {
            var leaf = find_leaf (id);
            if (leaf == null || leaf.parent == null) {
                return false;
            }

            leaf.parent.orientation = leaf.parent.orientation.flipped ();
            solve ();
            return true;
        }

        /**
         * Moves the given edge of a window's slot by `delta` pixels (positive grows the window towards that
         * edge). It moves the nearest split that has the window on the right side of it, and is clamped by
         * the minimum sizes. Returns false if the window has no edge there.
         */
        public bool resize (uint64 id, Direction edge, int delta) {
            var leaf = find_leaf (id);
            if (leaf == null) {
                return false;
            }

            solve ();

            Node child = leaf;
            unowned Fork? fork = leaf.parent;
            bool growing_first_child = edge == RIGHT || edge == DOWN;

            while (fork != null) {
                if (fork.orientation == edge.axis () && (fork.first == child) == growing_first_child) {
                    break;
                }

                child = fork;
                fork = fork.parent;
            }

            if (fork == null) {
                return false;
            }

            bool horizontal = fork.orientation == HORIZONTAL;
            int total = horizontal ? fork.rect.width : fork.rect.height;
            int available = total - gap;
            if (available <= 0) {
                return false;
            }

            int first_size = horizontal ? fork.first.rect.width : fork.first.rect.height;
            int wanted = growing_first_child ? first_size + delta : first_size - delta;

            var min_first = min_size (fork.first);
            var min_second = min_size (fork.second);
            int lowest = horizontal ? min_first.width : min_first.height;
            int highest = available - (horizontal ? min_second.width : min_second.height);
            if (lowest <= highest) {
                wanted = int.max (lowest, int.min (highest, wanted));
            }
            wanted = int.max (0, int.min (available, wanted));

            fork.ratio = (double) wanted / available;
            solve ();
            return true;
        }

        /** The window that is next to this one in the given direction, or 0. Doesn't wrap around. */
        /** The window showing in the slot under the point, or 0 if the point is outside every slot. */
        public uint64 window_at (int x, int y) {
            if (root == null) {
                return 0;
            }

            solve ();
            foreach (var leaf in all_leaves (root)) {
                var r = leaf.rect;
                if (x >= r.x && x < r.right && y >= r.y && y < r.bottom) {
                    return leaf.active_id ();
                }
            }

            return 0;
        }

        public uint64 neighbor (uint64 id, Direction direction) {
            var leaf = find_leaf (id);
            if (leaf == null) {
                return 0;
            }

            solve ();
            var from = leaf.rect;

            Leaf? best = null;
            int best_distance = int.MAX;
            int best_overlap = 0;

            foreach (var candidate in all_leaves (root)) {
                if (candidate == leaf) {
                    continue;
                }

                var to = candidate.rect;
                int distance;
                int overlap;

                switch (direction) {
                    case RIGHT:
                        distance = to.x - from.right;
                        overlap = span_overlap (from.y, from.bottom, to.y, to.bottom);
                        break;
                    case LEFT:
                        distance = from.x - to.right;
                        overlap = span_overlap (from.y, from.bottom, to.y, to.bottom);
                        break;
                    case DOWN:
                        distance = to.y - from.bottom;
                        overlap = span_overlap (from.x, from.right, to.x, to.right);
                        break;
                    default:
                        distance = from.y - to.bottom;
                        overlap = span_overlap (from.x, from.right, to.x, to.right);
                        break;
                }

                if (distance < 0 || overlap <= 0) {
                    continue;
                }

                if (distance < best_distance || (distance == best_distance && overlap > best_overlap)) {
                    best = candidate;
                    best_distance = distance;
                    best_overlap = overlap;
                }
            }

            return best != null ? best.active_id () : 0;
        }

        /** Moves the window into the stack of its neighbour in the given direction. */
        public bool stack_with (uint64 id, Direction direction) {
            var other = neighbor (id, direction);
            if (other == 0) {
                return false;
            }

            var leaf = find_leaf (id);
            var target = find_leaf (other);

            leaf.remove_at (leaf.index_of (id));
            if (leaf.length == 0) {
                remove_leaf (leaf);
            }

            target.append (id);
            target.active = target.length - 1;
            solve ();
            return true;
        }

        /**
         * Takes a window out of where it is and splits the target's slot with it, on the given side of the target.
         * Nothing changes (and false is returned) if the windows share a slot, or if the minimum sizes would no
         * longer fit.
         */
        public bool move_beside (uint64 id, uint64 target, Direction side) {
            var leaf = find_leaf (id);
            var target_leaf = find_leaf (target);
            if (id == target || leaf == null || target_leaf == null || leaf == target_leaf) {
                return false;
            }

            solve ();
            bool was_overflowing = overflow;

            // Take the window out, remembering how to put it back
            int index = leaf.index_of (id);
            bool was_stacked = leaf.length > 1;
            Fork? old_parent = leaf.parent;
            Node? old_sibling = null;
            if (was_stacked) {
                leaf.remove_at (index);
            } else {
                old_sibling = old_parent.sibling_of (leaf);
                remove_leaf (leaf);
            }

            // Split the target's slot with it
            var new_leaf = new Leaf ();
            new_leaf.append (id);
            var orientation = side == Direction.LEFT || side == Direction.RIGHT ? Orientation.HORIZONTAL : Orientation.VERTICAL;
            var fork = wrap (target_leaf, new_leaf, orientation);
            if (side == Direction.LEFT || side == Direction.UP) {
                fork.first = new_leaf;
                fork.second = target_leaf;
            }

            solve ();
            if (overflow && !was_overflowing) {
                // It does not fit: undo, in the reverse order
                replace (fork, target_leaf);
                if (was_stacked) {
                    leaf.append (id);
                    leaf.active = leaf.length - 1;
                } else {
                    replace (old_sibling, old_parent);
                    old_sibling.parent = old_parent;
                    leaf.parent = old_parent;
                }
                solve ();
                return false;
            }

            return true;
        }

        /** Takes a window out of its stack and gives it its own slot, if it fits. */
        public bool unstack (uint64 id) {
            var leaf = find_leaf (id);
            if (leaf == null || leaf.length < 2) {
                return false;
            }

            solve ();
            var orientation = leaf.rect.width >= leaf.rect.height ? Orientation.HORIZONTAL : Orientation.VERTICAL;

            var index = leaf.index_of (id);
            leaf.remove_at (index);

            var new_leaf = new Leaf ();
            new_leaf.append (id);
            var fork = wrap (leaf, new_leaf, orientation);
            solve ();

            if (overflow) {
                // No room for it: put everything back
                replace (fork, leaf);
                leaf.append (id);
                leaf.active = leaf.length - 1;
                solve ();
                return false;
            }

            return true;
        }

        /** Makes the window the visible one of its stack. */
        public bool set_active (uint64 id) {
            var leaf = find_leaf (id);
            if (leaf == null) {
                return false;
            }

            leaf.active = leaf.index_of (id);
            return true;
        }

        /** Moves to the next (or previous) tab of the window's stack and returns the new active window. */
        public uint64 cycle_stack (uint64 id, int delta = 1) {
            var leaf = find_leaf (id);
            if (leaf == null) {
                return 0;
            }

            int n = leaf.length;
            leaf.active = (((leaf.active + delta) % n) + n) % n;
            return leaf.active_id ();
        }

        /** How many windows share the slot of this one, itself included. */
        public int stack_size (uint64 id) {
            var leaf = find_leaf (id);
            return leaf != null ? leaf.length : 0;
        }

        /*
         * Internals
         */

        private static int span_overlap (int a_start, int a_end, int b_start, int b_end) {
            return int.min (a_end, b_end) - int.max (a_start, b_start);
        }

        private Leaf? find_leaf (uint64 id) {
            if (id == 0) {
                return null;
            }

            foreach (var leaf in all_leaves (root)) {
                if (leaf.index_of (id) >= 0) {
                    return leaf;
                }
            }

            return null;
        }

        private Leaf first_leaf (Node node) {
            Node current = node;
            while (current is Fork) {
                current = ((Fork) current).first;
            }
            return (Leaf) current;
        }

        private GenericArray<Leaf> all_leaves (Node? node) {
            var result = new GenericArray<Leaf> ();
            collect_leaves (node, result);
            return result;
        }

        private void collect_leaves (Node? node, GenericArray<Leaf> into) {
            if (node == null) {
                return;
            }

            if (node is Leaf) {
                into.add ((Leaf) node);
            } else {
                var fork = (Fork) node;
                collect_leaves (fork.first, into);
                collect_leaves (fork.second, into);
            }
        }

        private int count_nodes (Node? node) {
            int n = 0;
            foreach (var leaf in all_leaves (node)) {
                n += leaf.length;
            }
            return n;
        }

        /** Puts a new fork of `existing` and `added` where `existing` is in the tree. */
        private Fork wrap (Node existing, Node added, Orientation orientation) {
            // Read the parent first: creating the fork re-parents `existing`
            unowned Fork? parent = existing.parent;
            var fork = new Fork (orientation, existing, added);

            if (parent == null) {
                root = fork;
                fork.parent = null;
            } else {
                parent.replace_child (existing, fork);
            }

            return fork;
        }

        /** Puts `replacement` where `old` is in the tree. */
        private void replace (Node old, Node replacement) {
            unowned Fork? parent = old.parent;
            if (parent == null) {
                root = replacement;
                replacement.parent = null;
            } else {
                parent.replace_child (old, replacement);
            }
        }

        /** Takes an empty leaf out of the tree; its sibling takes the parent's place. */
        private void remove_leaf (Leaf leaf) {
            unowned Fork? parent = leaf.parent;
            if (parent == null) {
                root = null;
                return;
            }

            var sibling = parent.sibling_of (leaf);
            replace (parent, sibling);
        }

        private MinSize min_size (Node node) {
            if (node is Leaf) {
                var leaf = (Leaf) node;
                int width = 0;
                int height = 0;
                for (int i = 0; i < leaf.length; i++) {
                    var min = min_sizes.lookup (leaf.get_id (i));
                    if (min != null) {
                        width = int.max (width, min.width);
                        height = int.max (height, min.height);
                    }
                }
                return new MinSize (width, height);
            }

            var fork = (Fork) node;
            var a = min_size (fork.first);
            var b = min_size (fork.second);
            if (fork.orientation == HORIZONTAL) {
                return new MinSize (a.width + gap + b.width, int.max (a.height, b.height));
            }
            return new MinSize (int.max (a.width, b.width), a.height + gap + b.height);
        }

        private void place (Node node, Rect rect) {
            node.rect = rect;

            if (node is Leaf) {
                var leaf = (Leaf) node;
                for (int i = 0; i < leaf.length; i++) {
                    placements += Placement () {
                        id = leaf.get_id (i),
                        rect = rect,
                        visible = i == leaf.active
                    };
                }
                return;
            }

            var fork = (Fork) node;
            var min_first = min_size (fork.first);
            var min_second = min_size (fork.second);
            bool horizontal = fork.orientation == HORIZONTAL;

            int available = (horizontal ? rect.width : rect.height) - gap;
            if (available < 0) {
                available = 0;
                overflow = true;
            }

            int first_size = (int) Math.round (available * fork.ratio);

            int lowest = horizontal ? min_first.width : min_first.height;
            int highest = available - (horizontal ? min_second.width : min_second.height);
            if (lowest <= highest) {
                first_size = int.max (lowest, int.min (highest, first_size));
            } else {
                overflow = true;
            }

            first_size = int.max (0, int.min (available, first_size));
            int second_size = available - first_size;

            if (horizontal) {
                place (fork.first, Rect (rect.x, rect.y, first_size, rect.height));
                place (fork.second, Rect (rect.x + first_size + gap, rect.y, second_size, rect.height));
            } else {
                place (fork.first, Rect (rect.x, rect.y, rect.width, first_size));
                place (fork.second, Rect (rect.x, rect.y + first_size + gap, rect.width, second_size));
            }
        }
    }
}
