const std = @import("std");
const project = @import("project/build.zig");

pub fn build(b: *std.Build) void {
    const root = b.option([]const u8, "r4os-owner-root", "Module source directory") orelse
        @panic("The SDK module builder requires an explicit project root.");
    b.build_root = .{
        .path = root,
        .handle = std.Io.Dir.openDirAbsolute(b.graph.io, root, .{}) catch
            @panic("Cannot open the configured module directory."),
    };
    project.build(b);
}
