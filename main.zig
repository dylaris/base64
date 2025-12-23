const std = @import("std");

var stdout_buffer: [1024]u8 = undefined;
var stdout_writer = std.fs.File.stdout().writer(&stdout_buffer);
const stdout = &stdout_writer.interface;

var stderr_buffer: [1024]u8 = undefined;
var stderr_writer = std.fs.File.stderr().writer(&stderr_buffer);
const stderr = &stderr_writer.interface;

const Base64 = struct {
    table: *const [64]u8,

    pub fn init() Base64 {
        const upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        const lower = "abcdefghijklmnopqrstuvwxyz";
        const numbers = "0123456789";
        const other = "+/";
        return Base64{ .table = upper ++ lower ++ numbers ++ other };
    }

    fn charAt(self: Base64, index: usize) u8 {
        return self.table[index];
    }

    fn indexAs(self: Base64, ch: u8) !u8 {
        _ = self;
        return switch (ch) {
            'A'...'Z' => ch - 'A',
            'a'...'z' => ch - 'a' + 26,
            '0'...'9' => ch - '0' + 52,
            '+' => 62,
            '/' => 63,
            '=' => 0xff, // not important, decoder will ignore it
            else => error.InvalidBase64Char,
        };
    }

    fn encode1byte(self: Base64, input: []const u8, output: []u8) void {
        const x0 = input[0] >> 2;
        const x1 = (input[0] & 0x3) << 4;
        output[0] = self.charAt(x0);
        output[1] = self.charAt(x1);
        output[2] = '=';
        output[3] = '=';
    }

    fn encode2bytes(self: Base64, input: []const u8, output: []u8) void {
        const x0 = input[0] >> 2;
        const x1 = ((input[0] & 0x3) << 4) | (input[1] >> 4);
        const x2 = (input[1] & 0xf) << 2;
        output[0] = self.charAt(x0);
        output[1] = self.charAt(x1);
        output[2] = self.charAt(x2);
        output[3] = '=';
    }

    fn encode3bytes(self: Base64, input: []const u8, output: []u8) void {
        const x0 = input[0] >> 2;
        const x1 = ((input[0] & 0x3) << 4) | (input[1] >> 4);
        const x2 = ((input[1] & 0xf) << 2) | (input[2] >> 6);
        const x3 = input[2] & 0x3f;
        output[0] = self.charAt(x0);
        output[1] = self.charAt(x1);
        output[2] = self.charAt(x2);
        output[3] = self.charAt(x3);
    }

    pub fn encode(self: Base64, allocator: std.mem.Allocator, input: []const u8) ![]const u8 {
        const n_groups = try std.math.divFloor(usize, input.len, 3);
        const n_bytes = input.len - n_groups*3;
        const total_groups = if (n_bytes == 0) n_groups else n_groups + 1;

        const output = try allocator.alloc(u8, total_groups*4);
        errdefer allocator.free(output);

        for (0..n_groups) |i| {
            const input_slice = input[i*3..(i+1)*3];
            const output_slice = output[i*4..(i+1)*4];
            self.encode3bytes(input_slice, output_slice);
        }

        if (n_bytes == 1) {
            const input_slice = input[input.len-1..];
            const output_slice = output[output.len-4..];
            self.encode1byte(input_slice, output_slice);
        } else if (n_bytes == 2) {
            const input_slice = input[input.len-2..];
            const output_slice = output[output.len-4..];
            self.encode2bytes(input_slice, output_slice);
        }

        return output;
    }

    pub fn decode(self: Base64, allocator: std.mem.Allocator, input: []const u8) ![]const u8 {
        const n_groups = try std.math.divExact(usize, input.len, 4);
        const padding: usize = if (input[input.len-2] == '=')
            2
        else if (input[input.len-1] == '=')
            1
        else
            0;

        const output = try allocator.alloc(u8, n_groups*3 - padding);
        errdefer allocator.free(output);

        for (0..n_groups) |i| {
            const input_slice = input[i*4..(i+1)*4];
            const x0 = try self.indexAs(input_slice[0]);
            const x1 = try self.indexAs(input_slice[1]);
            const x2 = try self.indexAs(input_slice[2]);
            const x3 = try self.indexAs(input_slice[3]);
            if (i == n_groups - 1 and padding != 0) {
                const output_slice = output[i*3..];
                if (padding == 2) {
                    output_slice[0] = (x0 << 2) | (x1 >> 4);
                } else {
                    output_slice[0] = (x0 << 2) | (x1 >> 4);
                    output_slice[1] = ((x1 & 0xf) << 4) | (x2 >> 2);
                }
            } else {
                const output_slice = output[i*3..(i+1)*3];
                output_slice[0] = (x0 << 2) | (x1 >> 4);
                output_slice[1] = ((x1 & 0xf) << 4) | (x2 >> 2);
                output_slice[2] = ((x2 & 0x3) << 6) | x3;
            }
        }

        return output;
    }
};

fn usage(prog: []const u8) !void {
    try stderr.print("usage: {s} [--encode]|[--decode] <input>\n", .{prog});
    try stderr.flush();
}

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    const base64 = Base64.init();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len != 3) {
        try usage(args[0]);
        return;
    }

    const input = args[2][0..];
    var output: []const u8 = undefined;

    if (std.mem.eql(u8, args[1], "--encode")) {
        output = try base64.encode(allocator, input);
    } else if (std.mem.eql(u8, args[1], "--decode")) {
        output = try base64.decode(allocator, input);
    } else {
        try usage(args[0]);
        return;
    }
    defer allocator.free(output);

    try stdout.print("{s}\n", .{output});
    try stdout.flush();
}

test "encode" {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    const base64 = Base64.init();

    {
        const output = try base64.encode(allocator, "Man");
        defer allocator.free(output);
        try std.testing.expectEqualStrings(output, "TWFu");
    }

    {
        const output = try base64.encode(allocator, "Ma");
        defer allocator.free(output);
        try std.testing.expectEqualStrings(output, "TWE=");
    }

    {
        const output = try base64.encode(allocator, "M");
        defer allocator.free(output);
        try std.testing.expectEqualStrings(output, "TQ==");
    }
}

test "decode" {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    const base64 = Base64.init();

    {
        const output = try base64.decode(allocator, "TWFu");
        defer allocator.free(output);
        try std.testing.expectEqualStrings(output, "Man");
    }

    {
        const output = try base64.decode(allocator, "TWE=");
        defer allocator.free(output);
        try std.testing.expectEqualStrings(output, "Ma");
    }

    {
        const output = try base64.decode(allocator, "TQ==");
        defer allocator.free(output);
        try std.testing.expectEqualStrings(output, "M");
    }
}
