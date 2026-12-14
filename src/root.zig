const std = @import("std");
const os = @import("builtin").os.tag;

// owned tightly packed RGBA8 pixels with the top row first
pub const Image = @import("image.zig").Image;

// requesting screenshot
pub fn capture(allocator: std.mem.Allocator) !Image {
    return switch (os) {
        .linux => @import("backends/linux.zig").capture(allocator),
        .macos => @import("backends/macos.zig").capture(allocator),
        .windows => @import("backends/windows.zig").capture(allocator),
        else => error.UnsupportedPlatform,
    };
}
