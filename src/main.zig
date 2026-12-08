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
    data: ?[]u8 = null,
    fcs: u8,
};

pub fn make_packet(header: FrameHeader, alloc: std.mem.Allocator) ![]u8 {
    const ret = try alloc.alloc(u8, header.LEN + 5);
    @memset(ret, 0);
    @memcpy(ret[0..4], std.mem.asBytes(&header));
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
    var lb: u8 = undefined;
    lb = try reader.takeByte();
    std.debug.print("1 {x} ", .{lb});
    msg.header.SOF = lb; 
    lb = try reader.takeByte();
    std.debug.print("2 {x} ", .{lb});
    msg.header.LEN = lb;
    lb = try reader.takeByte();
    std.debug.print("3 {x} ", .{lb});
    msg.header.CMD0 = lb;
    lb = try reader.takeByte();
    std.debug.print("4 {x} ", .{lb});
    msg.header.CMD1 = lb;
    if(msg.header.LEN != 0) {
        msg.data = try alloc.alloc(u8, msg.header.LEN);
        for(0..msg.header.LEN) |i| {
            lb = try reader.takeByte();
            std.debug.print("data {x} ", .{lb});
            msg.data.?[i] = lb;
        }
    }
    lb = try reader.takeByte();
    std.debug.print("fcs {x} \n", .{lb});
    msg.fcs = lb;
    return msg;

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
    attrs.ispeed = .B115200;
    attrs.ospeed = .B115200;
    attrs.cc[@intFromEnum(std.posix.V.MIN)] = 1;
    try std.posix.tcsetattr(usb.handle, .NOW, attrs);
    

    var wbuf: [128]u8 = undefined;
    var rbuf: [128]u8 = undefined;
    var zigwriter = usb.writer(io, &wbuf);
    var zigreader = usb.reader(io, &rbuf);
    const zigbee_write = &zigwriter.interface;
    const zigbee_read = &zigreader.interface;
    const header = FrameHeader{.CMD0 = 0x21, .CMD1 = 0x1};
    _ = try zigbee_write.write(try make_packet(header, arena));
    try zigbee_write.flush();
    std.debug.print("Message sent!\n", .{});

    const msg = try read_message(zigbee_read, init.gpa);
    defer init.gpa.free(msg.data.?);
}

