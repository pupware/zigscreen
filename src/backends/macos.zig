const std = @import("std");
const png = @import("../png.zig");
const Image = @import("../image.zig").Image;

extern "c" fn mkdtemp([*:0]u8) ?[*:0]u8;

pub fn capture(a: std.mem.Allocator) !Image {
    var threaded = std.Io.Threaded.init(a, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var dir = "/tmp/zigscreen.XXXXXX".*;
    if (mkdtemp(&dir) == null) return error.CaptureFailed;
    defer std.Io.Dir.deleteDirAbsolute(io, &dir) catch {};
    const path = dir ++ "/shot.png";
    defer std.Io.Dir.deleteFileAbsolute(io, path) catch {};
    const result = std.process.run(a, io, .{ .argv = &.{ "/usr/sbin/screencapture", "-i", "-t", "png", path } }) catch |err| switch (err) {
        error.FileNotFound => return error.BackendUnavailable,
        error.AccessDenied => return error.PermissionDenied,
        else => return err,
    };
    defer a.free(result.stdout);
    defer a.free(result.stderr);
    if (!result.term.success()) {
        if (result.term == .exited and result.term.exited == 1 and result.stderr.len == 0)
            return error.CaptureCancelled;
        return error.CaptureFailed;
    }
    return png.load(a, io, path) catch |err| switch (err) {
        error.FileNotFound => error.CaptureCancelled,
        else => err,
    };
}
