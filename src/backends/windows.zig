const std = @import("std");
const image = @import("../image.zig");
const Handle = *anyopaque;
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const BitmapInfo = extern struct {
    size: u32 = 40,
    width: i32,
    height: i32,
    planes: u16 = 1,
    bits: u16 = 32,
    compression: u32 = 0,
    bytes: u32 = 0,
    x_resolution: i32 = 0,
    y_resolution: i32 = 0,
    colors: u32 = 0,
    important: u32 = 0,
    palette: u32 = 0,
};

extern "user32" fn MessageBoxW(?Handle, [*:0]const u16, [*:0]const u16, u32) callconv(.winapi) i32;
extern "user32" fn GetSystemMetrics(i32) callconv(.winapi) i32;
extern "user32" fn GetDC(?Handle) callconv(.winapi) ?Handle;
extern "user32" fn ReleaseDC(?Handle, Handle) callconv(.winapi) i32;
extern "gdi32" fn CreateCompatibleDC(Handle) callconv(.winapi) ?Handle;
extern "gdi32" fn CreateDIBSection(Handle, *const BitmapInfo, u32, *?[*]u8, ?Handle, u32) callconv(.winapi) ?Handle;
extern "gdi32" fn SelectObject(Handle, Handle) callconv(.winapi) ?Handle;
extern "gdi32" fn BitBlt(Handle, i32, i32, i32, i32, Handle, i32, i32, u32) callconv(.winapi) i32;
extern "gdi32" fn GdiFlush() callconv(.winapi) i32;
extern "gdi32" fn DeleteObject(Handle) callconv(.winapi) i32;
extern "gdi32" fn DeleteDC(Handle) callconv(.winapi) i32;

pub fn capture(a: std.mem.Allocator) !image.Image {
    const w = GetSystemMetrics(0);
    const h = GetSystemMetrics(1);
    if (w <= 0 or h <= 0) return error.DisplayNotFound;
    const im = try image.create(a, @intCast(w), @intCast(h));
    errdefer im.deinit();
    const display = GetDC(null) orelse return error.CaptureFailed;
    defer _ = ReleaseDC(null, display);
    const dc = CreateCompatibleDC(display) orelse return error.CaptureFailed;
    defer _ = DeleteDC(dc);
    var data: ?[*]u8 = null;
    const bitmap = CreateDIBSection(display, &.{ .width = w, .height = -h }, 0, &data, null, 0) orelse return error.CaptureFailed;
    defer _ = DeleteObject(bitmap);
    const old = SelectObject(dc, bitmap) orelse return error.CaptureFailed;
    defer _ = SelectObject(dc, old);
    if (BitBlt(dc, 0, 0, w, h, display, 0, 0, 0x00cc0020) == 0 or GdiFlush() == 0) return error.CaptureFailed;
    const pixels = data orelse return error.CaptureFailed;
    var i: usize = 0;
    while (i < im.pixels.len) : (i += 4)
        im.pixels[i..][0..4].* = .{ pixels[i + 2], pixels[i + 1], pixels[i], 255 };
    return im;
}
