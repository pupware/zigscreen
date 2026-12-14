const std = @import("std");
const Image = @import("../image.zig").Image;
const png = @import("../png.zig");
const Bus = *opaque {};
const Message = *opaque {};
const Str = [*:0]const u8;
const service = "org.freedesktop.portal.Desktop";
const request = "org.freedesktop.portal.Request";

// load the system D-Bus API only when a screenshot is requested
const Api = struct {
    sd_bus_open_user: *const fn (*?Bus) callconv(.c) c_int,
    sd_bus_unref: *const fn (?Bus) callconv(.c) ?Bus,
    sd_bus_match_signal: *const fn (Bus, ?*anyopaque, Str, ?Str, Str, Str, ?*anyopaque, ?*anyopaque) callconv(.c) c_int,
    sd_bus_call_method: *const fn (Bus, Str, Str, Str, Str, ?*anyopaque, *?Message, Str, ...) callconv(.c) c_int,
    sd_bus_wait: *const fn (Bus, u64) callconv(.c) c_int,
    sd_bus_process: *const fn (Bus, *?Message) callconv(.c) c_int,
    sd_bus_message_get_path: *const fn (Message) callconv(.c) ?Str,
    sd_bus_message_is_signal: *const fn (Message, Str, Str) callconv(.c) c_int,
    sd_bus_message_read: *const fn (Message, Str, ...) callconv(.c) c_int,
    sd_bus_message_enter_container: *const fn (Message, u8, Str) callconv(.c) c_int,
    sd_bus_message_skip: *const fn (Message, Str) callconv(.c) c_int,
    sd_bus_message_exit_container: *const fn (Message) callconv(.c) c_int,
    sd_bus_message_unref: *const fn (?Message) callconv(.c) ?Message,
};

fn status(rc: c_int) !void {
    switch (rc) {
        -1, -13 => return error.PermissionDenied,
        -2, -6, -53, -95, -107, -111, -113 => return error.BackendUnavailable,
        else => if (rc < 0) return error.CaptureFailed,
    }
}

fn response(code: u32) !void {
    return switch (code) {
        0 => {},
        1 => error.CaptureCancelled,
        else => error.CaptureFailed,
    };
}

pub fn capture(a: std.mem.Allocator) !Image {
    if (std.c.getenv("WAYLAND_DISPLAY") == null and std.c.getenv("DISPLAY") == null and std.c.getenv("WAYLAND_SOCKET") == null)
        return error.DisplayNotFound;
    if (std.c.getenv("DBUS_SESSION_BUS_ADDRESS")) |addr| {
        const s = std.mem.span(addr);
        if (!std.mem.startsWith(u8, s, "unix:") or std.mem.indexOfScalar(u8, s, ';') != null) return error.BackendUnavailable;
    }
    var lib = std.DynLib.open("libsystemd.so.0") catch return error.BackendUnavailable;
    defer lib.close();
    var api: Api = undefined;
    inline for (@typeInfo(Api).@"struct".field_names) |name| {
        @field(api, name) = lib.lookup(@TypeOf(@field(api, name)), name) orelse return error.BackendUnavailable;
    }
    var connection: ?Bus = null;
    try status(api.sd_bus_open_user(&connection));
    const bus = connection orelse return error.BackendUnavailable;
    defer _ = api.sd_bus_unref(bus);

    // subscribe before calling screenshot
    try status(api.sd_bus_match_signal(bus, null, service, null, request, "Response", null, null));
    var reply: ?Message = null;
    defer _ = api.sd_bus_message_unref(reply);
    try status(api.sd_bus_call_method(bus, service, "/org/freedesktop/portal/desktop", "org.freedesktop.portal.Screenshot", "Screenshot", null, &reply, "sa{sv}", @as(Str, ""), @as(c_int, 1), @as(Str, "interactive"), @as(Str, "b"), @as(c_int, 1)));
    var handle: Str = undefined;
    if (api.sd_bus_message_read(reply orelse return error.CaptureFailed, "o", &handle) <= 0) return error.CaptureFailed;
    while (true) {
        var message: ?Message = null;
        defer _ = api.sd_bus_message_unref(message);
        const rc = api.sd_bus_process(bus, &message);
        try status(rc);
        if (rc == 0) {
            if (api.sd_bus_wait(bus, 120_000_000) <= 0) return error.CaptureFailed;
            continue;
        }
        const m = message orelse continue;
        if (api.sd_bus_message_is_signal(m, request, "Response") <= 0) continue;
        const path = api.sd_bus_message_get_path(m) orelse continue;
        if (!std.mem.eql(u8, std.mem.span(path), std.mem.span(handle))) continue;
        var code: u32 = undefined;
        if (api.sd_bus_message_read(m, "u", &code) <= 0) return error.CaptureFailed;
        try response(code);
        if (api.sd_bus_message_enter_container(m, 'a', "{sv}") <= 0) return error.CaptureFailed;
        while (api.sd_bus_message_enter_container(m, 'e', "sv") > 0) {
            var key: Str = undefined;
            if (api.sd_bus_message_read(m, "s", &key) <= 0) return error.CaptureFailed;
            if (std.mem.eql(u8, std.mem.span(key), "uri")) {
                var uri: Str = undefined;
                if (api.sd_bus_message_read(m, "v", @as(Str, "s"), &uri) <= 0) return error.CaptureFailed;
                return loadUri(a, std.mem.span(uri));
            }
            try status(api.sd_bus_message_skip(m, "v"));
            try status(api.sd_bus_message_exit_container(m));
        }
        return error.CaptureFailed;
    }
}

fn loadUri(a: std.mem.Allocator, uri: []const u8) !Image {
    if (!std.mem.startsWith(u8, uri, "file:///")) return error.InvalidImage;
    const buf = try a.dupe(u8, uri[7..]);
    defer a.free(buf);
    const path = std.Uri.percentDecodeInPlace(buf);
    if (std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidImage;
    var threaded = std.Io.Threaded.init(a, .{});
    defer threaded.deinit();
    return png.load(a, threaded.io(), path);
}
