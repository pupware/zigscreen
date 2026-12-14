const std = @import("std");
const image = @import("image.zig");
const flate = std.compress.flate;
const signature = "\x89PNG\r\n\x1a\n";

fn chunk(w: *std.Io.Writer, tag: *const [4]u8, data: []const u8) !void {
    var crc = std.hash.Crc32.init();
    crc.update(tag);
    crc.update(data);
    try w.writeInt(u32, @intCast(data.len), .big);
    try w.writeAll(tag);
    try w.writeAll(data);
    try w.writeInt(u32, crc.final(), .big);
}

pub fn encode(im: image.Image, w: *std.Io.Writer) !void {
    if (im.pixels.len != try image.size(im.width, im.height)) return error.InvalidImage;
    try w.writeAll(signature);
    var header: [13]u8 = @splat(0);
    std.mem.writeInt(u32, header[0..4], im.width, .big);
    std.mem.writeInt(u32, header[4..8], im.height, .big);
    header[8] = 8;
    header[9] = 6;
    try chunk(w, "IHDR", &header);

    var compressed = try std.Io.Writer.Allocating.initCapacity(im.allocator, 4096);
    defer compressed.deinit();
    const window = try im.allocator.alloc(u8, flate.max_window_len);
    defer im.allocator.free(window);
    var z = try flate.Compress.init(&compressed.writer, window, .zlib, .fastest);
    var rows = std.mem.window(u8, im.pixels, @as(usize, im.width) * 4, @as(usize, im.width) * 4);
    while (rows.next()) |row| {
        try z.writer.writeByte(0);
        try z.writer.writeAll(row);
        if (compressed.writer.end >= 65536) {
            try chunk(w, "IDAT", compressed.written());
            compressed.writer.end = 0;
        }
    }
    try z.finish();
    var parts = std.mem.window(u8, compressed.written(), 1 << 20, 1 << 20);
    while (parts.next()) |part| try chunk(w, "IDAT", part);
    try chunk(w, "IEND", "");
}

pub fn load(a: std.mem.Allocator, io: std.Io, path: []const u8) !image.Image {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(512 << 20));
    defer a.free(bytes);
    return decode(a, bytes);
}

fn paeth(left: u8, up: u8, corner: u8) u8 {
    const x = @as(i16, up) - corner;
    const y = @as(i16, left) - corner;
    if (@abs(x) <= @abs(y) and @abs(x) <= @abs(x + y)) return left;
    return if (@abs(y) <= @abs(x + y)) up else corner;
}

// desktop portals and screencapture normally make non-interlaced RGB(A)
fn decode(a: std.mem.Allocator, file: []u8) !image.Image {
    if (!std.mem.startsWith(u8, file, signature)) return error.InvalidImage;
    var rest = file[8..];
    var width: u32 = 0;
    var height: u32 = 0;
    var channels: usize = 0;
    var used: usize = 0;
    while (rest.len >= 12) {
        const n: usize = std.mem.readInt(u32, rest[0..4], .big);
        if (n > rest.len - 12) return error.InvalidImage;
        const tag = rest[4..8];
        const data = rest[8..][0..n];
        if (std.hash.Crc32.hash(rest[4 .. 8 + n]) != std.mem.readInt(u32, rest[8 + n ..][0..4], .big))
            return error.InvalidImage;
        rest = rest[12 + n ..];
        if (channels == 0) {
            if (!std.mem.eql(u8, tag, "IHDR") or n != 13 or data[8] != 8 or
                !std.mem.eql(u8, data[10..], "\x00\x00\x00")) return error.InvalidImage;
            width = std.mem.readInt(u32, data[0..4], .big);
            height = std.mem.readInt(u32, data[4..8], .big);
            if (try image.size(width, height) > 512 << 20) return error.InvalidDimensions;
            channels = switch (data[9]) {
                2 => 3,
                6 => 4,
                else => return error.InvalidImage,
            };
        } else if (std.mem.eql(u8, tag, "IDAT")) {
            // compact IDAT payloads into the already consumed part of the file
            std.mem.copyForwards(u8, file[used..], data);
            used += n;
        } else if (std.mem.eql(u8, tag, "IEND")) {
            if (n != 0 or rest.len != 0 or used == 0) return error.InvalidImage;
            break;
        } else if ((tag[0] & 32 == 0 and !std.mem.eql(u8, tag, "PLTE")) or std.mem.eql(u8, tag, "tRNS")) return error.InvalidImage;
    } else return error.InvalidImage;

    const im = try image.create(a, width, height);
    errdefer im.deinit();
    const window = try a.alloc(u8, flate.max_window_len);
    defer a.free(window);
    var input = std.Io.Reader.fixed(file[0..used]);
    var z = flate.Decompress.init(&input, .zlib, window);
    const stride = @as(usize, width) * 4;
    for (0..height) |y| {
        const filter = z.reader.takeByte() catch return error.InvalidImage;
        const row = im.pixels[y * stride ..][0..stride];
        z.reader.readSliceAll(row[0 .. width * channels]) catch return error.InvalidImage;
        if (channels == 3) {
            var x = width;
            while (x > 0) {
                x -= 1;
                const rgb = row[x * 3 ..][0..3].*;
                row[x * 4 ..][0..4].* = .{ rgb[0], rgb[1], rgb[2], 255 };
            }
        }
        for (row, 0..) |*v, i| {
            if (channels == 3 and i % 4 == 3) continue;
            const left = if (i >= 4) row[i - 4] else 0;
            const up = if (y > 0) im.pixels[(y - 1) * stride + i] else 0;
            const corner = if (y > 0 and i >= 4) im.pixels[(y - 1) * stride + i - 4] else 0;
            v.* +%= switch (filter) {
                0 => @as(u8, 0),
                1 => left,
                2 => up,
                3 => @intCast((@as(u16, left) + up) / 2),
                4 => paeth(left, up, corner),
                else => return error.InvalidImage,
            };
        }
    }
    if (z.reader.takeByte()) |_| return error.InvalidImage else |err| {
        if (err != error.EndOfStream) return error.InvalidImage;
    }
    return im;
}
