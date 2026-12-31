//! `reticle-window [ADDRESS] [MAX_SECONDS]`: a browser for a person, or one page that an agent shares with
//! the desktop. The README has the options.
const std = @import("std");
const agent = @import("agent.zig");
const human = @import("human.zig");
const platform = @import("platform.zig");
const user_agent = @import("session").user_agent;

const usage =
    \\usage: reticle-window [ADDRESS] [MAX_SECONDS] [options]
    \\
    \\  --profile DIR   keep tabs, cookies and storage there
    \\  --ephemeral     keep nothing
    \\  --user-agent UA what servers and pages are told that this browser is
    \\  --agent         show one page and take commands on the standard input;
    \\                  the default with an address when that is a pipe or a file
    \\  --human         be a browser although it is one
    \\  --help
    \\
;

pub const Arguments = struct {
    address: ?[]const u8 = null,
    max_seconds: ?u31 = null,
    mode: enum { agent, human, by_input } = .by_input,
    profile: ?[]const u8 = null,
    is_ephemeral: bool = false,
    user_agent: ?[]const u8 = null,
    is_help: bool = false,

    fn parse(args: []const [:0]const u8) !Arguments {
        var self: Arguments = .{};
        var is_after_options = false;
        var i: usize = 0;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (!is_after_options and std.mem.startsWith(u8, arg, "--")) {
                const Option = enum { @"--", @"--agent", @"--human", @"--ephemeral", @"--profile", @"--user-agent", @"--help" };
                switch (std.meta.stringToEnum(Option, arg) orelse return error.UnknownOption) {
                    .@"--" => is_after_options = true,
                    .@"--agent" => self.mode = .agent,
                    .@"--human" => self.mode = .human,
                    .@"--ephemeral" => self.is_ephemeral = true,
                    .@"--help" => self.is_help = true,
                    .@"--profile" => {
                        i += 1;
                        if (i == args.len or args[i].len == 0) return error.ExpectedDirectory;
                        self.profile = args[i];
                    },
                    .@"--user-agent" => {
                        i += 1;
                        if (i == args.len or !user_agent.isValid(args[i])) return error.ExpectedUserAgent;
                        self.user_agent = args[i];
                    },
                }
            } else if (self.address == null) {
                self.address = arg;
            } else if (self.max_seconds == null) {
                self.max_seconds = try std.fmt.parseInt(u31, arg, 10);
            } else return error.TooManyArguments;
        }
        if (self.is_ephemeral and self.profile != null) return error.ProfileIsEphemeral;
        return self;
    }
};

fn endAfter(io: std.Io, seconds: i64) void {
    std.Io.sleep(io, .fromSeconds(seconds), .awake) catch return;
    std.process.exit(3);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const wanted = Arguments.parse(args[@min(1, args.len)..]) catch |err| {
        std.debug.print("{t}\n\n{s}", .{ err, usage });
        std.process.exit(2);
    };
    if (wanted.is_help) {
        std.debug.print("{s}", .{usage});
        return;
    }
    const is_agent = switch (wanted.mode) {
        .agent => true,
        .human => false,
        .by_input => wanted.address != null and platform.hasPipedInput(init.io),
    };
    if (is_agent and wanted.address == null) return error.ExpectedAddress;
    if (wanted.max_seconds) |seconds| {
        const limit = try std.Thread.spawn(.{}, endAfter, .{ init.io, seconds });
        limit.detach();
    }
    // The reader of the standard input may still be blocked on a live pipe.
    if (is_agent) std.process.exit(if (try agent.run(init, wanted.address.?, wanted.user_agent)) 0 else 1);
    try human.run(init, .{
        .address = wanted.address,
        .profile = wanted.profile,
        .is_ephemeral = wanted.is_ephemeral,
        .user_agent = wanted.user_agent orelse user_agent.default,
    });
}
