# zigscreen
A lightweight, cross-platform screenshot library for Zig

### Features
- Windows 11, Linux X11, Linux Wayland and macOS
- RGBA8 pixel access
- PNG encoding
- No third-party Zig dependencies
- No telemetry or usage data collection

### Usage
```
const std = @import("std");
const zigscreen = @import("src/root.zig");

pub fn main() !void {
    const image = try zigscreen.capture(std.heap.page_allocator);
    defer image.deinit();
    try image.save("image.png");
}
```

Linux and macOS:
```sh
zig run example.zig -lc
```

Windows:
```sh
zig run example.zig -luser32 -lgdi32
```

### Status
Experimental

### Note
On Wayland, the system screenshot portal may save an additional image in the Pictures directory. That'll be fixed in the future.

I created this project because Zig ecosystem currently lacks a simple, independent screenshot library. Feel free to use my code.