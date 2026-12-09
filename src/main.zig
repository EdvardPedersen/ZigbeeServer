const std = @import("std");
const Io = std.Io;

const FrameHeader = packed struct(u32) {
    SOF: u8 = 0xFE,
    LEN: u8 = 0x0,
    CMD0: u8 = 0x0,
    CMD1: u8 = 0x0,
};

const Message = struct {
    header: FrameHeader,
    data: ?[]const u8 = null,
    fcs: u8 = 0,
};

pub fn make_packet(message: Message, alloc: std.mem.Allocator) ![]u8 {
    const ret = try alloc.alloc(u8, message.header.LEN + 5);
    @memset(ret, 0);
    @memcpy(ret[0..4], std.mem.asBytes(&message.header));
    if(message.data) |data| {
        @memcpy(ret[4..message.header.LEN + 4], data);
    }
    fix_fcs(ret);
    return ret;
}

pub fn fix_fcs(data: []u8) void {
    var xor: u8 = 0;
    for(data[1..data.len - 1]) |item| {
        xor ^= item;
    }
    data[data.len - 1] = xor;
}

pub fn read_message(reader: *std.Io.Reader, alloc: std.mem.Allocator) !Message {
    var msg : Message = undefined;
    var fcs_should_be: u8 = 0;
    msg.header.SOF = try reader.takeByte();
    msg.header.LEN = try reader.takeByte();
    fcs_should_be ^= msg.header.LEN;
    msg.header.CMD0 = try reader.takeByte();
    fcs_should_be ^= msg.header.CMD0;
    msg.header.CMD1 = try reader.takeByte();
    fcs_should_be ^= msg.header.CMD1;
    if(msg.header.LEN != 0) {
        var tmpdata = try alloc.alloc(u8, msg.header.LEN);
        for(0..msg.header.LEN) |i| {
            tmpdata[i] = try reader.takeByte();
            fcs_should_be ^= tmpdata[i];
        }
        msg.data = tmpdata;
    }
    msg.fcs = try reader.takeByte();
    if(msg.fcs != fcs_should_be) std.debug.print("FCS didn't match!\n", .{});
    return msg;

}

pub fn make_enable_join() Message {
    return .{.header = .{.LEN = 0x4, .CMD0 = 0x25, .CMD1 = 0x36}, .data = &.{0xfc, 0xff, 0x3c, 0x00}};
}

pub fn make_ping() Message {
    return .{.header = .{.CMD0 = 0x21, .CMD1 = 0x1}};
}

pub fn make_get_device_info() Message {
    return .{.header = .{.CMD0 = 0x27}};
}

pub fn make_restart() Message {
    return .{.header = .{.LEN = 0x1, .CMD0 = 0x41, .CMD1 = 0x00}, .data = &.{0x1}};
}

pub fn print_message(msg: Message) void {
    std.debug.print("Header: {x} {x} {x} {x}\n", .{msg.header.SOF, msg.header.LEN, msg.header.CMD0, msg.header.CMD1});
    if(msg.data) |data| {
        std.debug.print("Data: ", .{});
        for(data) |byte| {
            std.debug.print("{x} ", .{byte});
        }
        std.debug.print("\n", .{});
    }
    std.debug.print("FCS: {x}\n", .{msg.fcs});
}

pub fn send_message(message: Message, writer: *std.Io.Writer, alloc: std.mem.Allocator) !void {
    const packet = try make_packet(message, alloc);
    defer alloc.free(packet);
    _ = try writer.write(packet);
    try writer.flush();
}

pub fn main(init: std.process.Init) !void {
    std.debug.print("All your {s} are belong to us.\n", .{"codebase"});
    const arena: std.mem.Allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    for (args) |arg| {
        std.log.info("arg: {s}", .{arg});
    }
    const io = init.io;

    // Open the Zigbee dongle
    const usb = try std.Io.Dir.openFileAbsolute(io, "/dev/ttyUSB0", .{.mode = .read_write});
    // Make it raw
    var attrs = try std.posix.tcgetattr(usb.handle);
    attrs.iflag = .{};
    attrs.oflag = .{};
    attrs.lflag = .{};
    attrs.cflag = .{.CSIZE = .CS8, .CREAD = true, .CLOCAL = true};
    attrs.cflag = @bitCast(@as(u32, @bitCast(attrs.cflag)) | 0o10002);
    attrs.cc[@intFromEnum(std.posix.V.MIN)] = 0;
    try std.posix.tcsetattr(usb.handle, .NOW, attrs);
    

    var wbuf: [128]u8 = undefined;
    var rbuf: [128]u8 = undefined;
    var zigwriter = usb.writer(io, &wbuf);
    var zigreader = usb.reader(io, &rbuf);
    const zigbee_write = &zigwriter.interface;
    const zigbee_read = &zigreader.interface;

    var to_send: std.Deque(Message) = .empty;
    //try to_send.pushBack(init.gpa, make_ping());
    try to_send.pushBack(init.gpa, make_get_device_info());
    //try to_send.pushBack(init.gpa, make_enable_join());

    while(true) {
        if(to_send.popFront()) |message| {
            try send_message(message, zigbee_write, init.gpa);
        }
        const msg = read_message(zigbee_read, init.gpa) catch continue;
        if(msg.header.CMD0 == 0x67 and msg.header.CMD1 == 0x00 and msg.data.?[12] == 0x00) {
            std.debug.print("Device not started, starting...\n", .{});
            try to_send.pushBack(init.gpa, make_restart());
        }
        print_message(msg);
        init.gpa.free(msg.data.?);
    }
}

