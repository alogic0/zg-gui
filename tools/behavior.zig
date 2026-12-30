//! Private synchronous ABI for the shared DOM host. No application state is
//! retained here. Each decision borrows its input until it returns.
const gui = @import("zg_gui");
const Keyboard = gui.browser.Keyboard;
const Dialog = gui.browser.Dialog;
const FormState = gui.browser.FormState;
const std = @import("std");

var key_bytes: [Keyboard.max_key_bytes]u8 = undefined;
var text_bytes: [Keyboard.max_declaration_bytes]u8 = undefined;

pub export fn keyBuffer() usize {
    return @intFromPtr(&key_bytes);
}
pub export fn textBuffer() usize {
    return @intFromPtr(&text_bytes);
}
pub export fn keyCapacity() u32 {
    return key_bytes.len;
}
pub export fn textCapacity() u32 {
    return text_bytes.len;
}

fn key(length: u32, flags: u32) ?Keyboard.Key {
    if (length == 0 or length > key_bytes.len or flags > 127) return null;
    return .{
        .key = key_bytes[0..length],
        .ctrl = flags & 1 != 0,
        .meta = flags & 2 != 0,
        .alt = flags & 4 != 0,
        .shift = flags & 8 != 0,
        .composing = flags & 16 != 0,
        .prevented = flags & 32 != 0,
        .editing = flags & 64 != 0,
    };
}

pub export fn matches(length: u32, flags: u32, size: u32) bool {
    if (size > text_bytes.len) return false;
    return Keyboard.matches(.{ .event = key(length, flags) orelse return false, .declaration = text_bytes[0..size] });
}

pub export fn rove(length: u32, flags: u32, size: u32, count: u32, current: i32) i32 {
    if (size > text_bytes.len or current < -1 or count > std.math.maxInt(i32)) return -1;
    const index = Keyboard.rove(.{
        .event = key(length, flags) orelse return -1,
        .orientation = text_bytes[0..size],
        .count = count,
        .current = if (current < 0) null else @intCast(current),
    }) orelse return -1;
    return @intCast(index);
}

pub export fn dialog(event: u32, position: u32, facts: u32, length: u32, flags: u32) u32 {
    const kind = std.enums.fromInt(Dialog.Event, event) orelse return 0;
    if (facts > 15) return 0;
    return @backingInt(Dialog.decide(.{
        .event = kind,
        .current = std.enums.fromInt(Dialog.Position, position) orelse return 0,
        .has_items = facts & 1 != 0,
        .remembered = facts & 2 != 0,
        .can_restore = facts & 4 != 0,
        .related_outside = facts & 8 != 0,
        .key = if (kind == .key) key(length, flags) orelse return 0 else .{ .key = "" },
    }));
}

pub export fn formState(event: u32, previous: u32) u32 {
    if (previous > 7) return 0;
    const state = FormState{ .dirty = previous & 2 != 0, .touched = previous & 4 != 0 };
    const next = state.transition(std.enums.fromInt(FormState.Event, event) orelse return 0);
    return next.flags();
}

pub export fn interaction(event: u32, facts: u32) u32 {
    return @backingInt(gui.browser.Interactions.fromWire(event, facts));
}

// Copy all five values before the next call. Converting u32 indices to
// doubles is exact, and lets the host read one aligned result.
var slice: [5]f64 = undefined;
pub export fn windowSlice(top: f64, height: f64, row: f64, count: u32, overscan: u32) usize {
    const result = gui.Window.calculatePixels(.{
        .scroll_top = top,
        .viewport_height = height,
        .item_height = row,
        .total_items = count,
        .overscan = overscan,
    }) catch gui.Window.PixelSlice{};
    slice = .{ @floatFromInt(result.start_index), @floatFromInt(result.end_index), result.top_spacer, result.bottom_spacer, result.total_height };
    return @intFromPtr(&slice);
}

pub export fn routeEvent(event: u32, control: u32, flags: u32) u32 {
    const Dispatch = gui.browser.Dispatch;
    if (flags > 31) return 0;
    return @backingInt(Dispatch.decide(.{
        .event = std.enums.fromInt(Dispatch.Event, event) orelse return 0,
        .control = std.enums.fromInt(Dispatch.Control, control) orelse return 0,
        .disabled = flags & 1 != 0,
        .inert = flags & 2 != 0,
        .primary = flags & 4 != 0,
        .modified = flags & 8 != 0,
        .prevented = flags & 16 != 0,
    }));
}

pub export fn observedSize(length: u32, width: f64) u32 {
    if (length > text_bytes.len) return 0;
    const label = gui.browser.Breakpoints.choose(text_bytes[0..length], width) catch return 0;
    @memmove(text_bytes[0..label.len], label);
    return @intCast(label.len);
}

pub export fn optimistic(event: u32, pending: u32, flags: u32) u32 {
    return @backingInt(gui.browser.Optimistic.fromWire(.{ .event = event, .pending = pending, .flags = flags }));
}

pub export fn lifecycle(state: u32, event: u32, hydrate: u32) i32 {
    return gui.browser.Lifecycle.fromWire(.{ .state = state, .event = event, .hydrate = hydrate });
}

const Navigation = gui.browser.Navigation;

pub export fn navigationLink(flags: u32) bool {
    return Navigation.linkWire(flags);
}
pub export fn navigationPop(flags: u32) u32 {
    return Navigation.popWire(flags);
}
pub export fn navigationDelta(from_step: f64, to_step: f64, from_index: f64, to_index: f64) i32 {
    return Navigation.distance(.{ .from_step = from_step, .to_step = to_step, .from_index = from_index, .to_index = to_index }) orelse 0;
}
pub export fn navigationScroll(flags: u32, remembered: f64, stored: f64) u32 {
    return Navigation.scrollWire(.{ .flags = flags, .remembered = remembered, .stored = stored });
}
pub export fn navigationTraverse(delta: f64) bool {
    return Navigation.canTraverse(delta);
}

pub export fn hydration(event: u32, mode: u32, pending: u32, flags: u32) i32 {
    return gui.browser.Hydration.fromWire(.{ .event = event, .mode = mode, .pending = pending, .flags = flags });
}

pub export fn dateTime(mode: u32, length: u32, year: i32, month: i32, day: i32, hour: i32, minute: i32, second: i32, millisecond: i32, offset: i32) i32 {
    const DT = gui.browser.DateTime;
    if (length > text_bytes.len) return -2;
    return DT.render(.{
        .mode = std.enums.fromInt(DT.Mode, mode) orelse return -2,
        .value = text_bytes[0..length],
        .local = .{
            .year = year,
            .month = month,
            .day = day,
            .hour = hour,
            .minute = minute,
            .second = second,
            .millisecond = millisecond,
        },
        .offset_minutes = offset,
    }, &text_bytes) catch -2;
}

pub export fn reconcile(kind: u32, event: u32, revision: u32, previous: u32, flags: u32) i32 {
    return gui.browser.Reconcile.fromWire(.{ .kind = kind, .event = event, .revision = revision, .previous = previous, .flags = flags });
}

var motion_result: [4]f64 = undefined;
pub export fn motion(event: u32, phase: u32, flags: u32, timeout: f64, x0: f64, y0: f64, x1: f64, y1: f64) usize {
    motion_result = gui.browser.Motion.fromWire(.{
        .event = event,
        .phase = phase,
        .flags = flags,
        .timeout = timeout,
        .x0 = x0,
        .y0 = y0,
        .x1 = x1,
        .y1 = y1,
    });
    return @intFromPtr(&motion_result);
}

pub export fn fileOperation(event: u32, flags: u32, count: u32, bytes: f64, limit: u32) i32 {
    return gui.browser.Files.fromWire(.{ .event = event, .flags = flags, .count = count, .bytes = bytes, .limit = limit });
}
