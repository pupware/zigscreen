const std = @import("std");

pub const Image = struct {
    width: u32,
    height: u32,
    pixels: []u8,
    allocator: std.mem.Allocator,

    // release the pixel buffer
    pub fn deinit(self: Image) void {
        self.allocator.free(self.pixels);
    }

    // encode as png and replace the file at path
    pub fn save(self: Image, path: []const u8) !void {
        if (self.pixels.len != try size(self.width, self.height)) return error.InvalidImage;
        var threaded = std.Io.Threaded.init(self.allocator, .{});
        defer threaded.deinit();
        const io = threaded.io();
        const file = try std.Io.Dir.cwd().createFile(io, path, .{});
        defer file.close(io);
        var buffer: [4096]u8 = undefined;
        var output = file.writerStreaming(io, &buffer);
        try @import("png.zig").encode(self, &output.interface);
        try output.interface.flush();
    }
};

pub fn size(width: u32, height: u32) !usize {
    if (width == 0 or height == 0 or width > 0x7fffffff or height > 0x7fffffff)
        return error.InvalidDimensions;
    const count = std.math.mul(usize, width, height) catch return error.InvalidDimensions;
    return std.math.mul(usize, count, 4) catch error.InvalidDimensions;
}

pub fn create(a: std.mem.Allocator, w: u32, h: u32) !Image {
    return .{ .width = w, .height = h, .allocator = a, .pixels = try a.alloc(u8, try size(w, h)) };
}
