const std = @import("std");
const Harness = @import("../browser_harness.zig").Harness;

test "native interactions: modal focus, drawers, disclosures and file selection" {
    var guard = try Harness.getSession(std.testing.allocator, std.testing.io);
    defer guard.deinit();
    try guard.goto("/interaction-host.js");
    try guard.evalCheck(@embedFile("interaction_host_checks.js"));
}
