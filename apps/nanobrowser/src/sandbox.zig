//! The renderer's sandbox on Linux: a user namespace of its own, a mount
//! namespace it may set a root in, a network namespace with no interfaces,
//! and a seccomp filter that takes away making sockets. What it needs is
//! already open when it enters (the channel, the frame's shared memory, the
//! fonts the browser sends), so its root can hold nothing.
//!
//! Where the kernel doesn't let a process unshare (a locked-down container),
//! it says so and the renderer goes on unsandboxed: the probe reports what
//! stayed open instead of pretending.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;

const enabled = builtin.os.tag == .linux;

/// What was applied: each false is something the kernel refused.
pub const Report = struct {
    user: bool = false,
    mount: bool = false,
    net: bool = false,
    root: bool = false,
    seccomp: bool = false,
    limits: bool = false,

    pub fn sandboxed(r: Report) bool {
        return r.user and r.mount and r.net and r.root and r.seccomp and r.limits;
    }
};

/// The caps put on the renderer: backstops against a runaway page, not
/// budgets. A page that needs more than these is not a page.
pub const address_space: u64 = 2 << 30; // 2 GiB mapped, JIT included
pub const file_size: u64 = 1 << 20; // it writes no files; its log fits
pub const cpu_seconds: u64 = 3600; // an hour of CPU, then the kernel ends it

/// Whether the address space is as closed as it gets.
pub const Probe = struct {
    /// A socket could still be made.
    socket: bool = false,
    /// `/etc/passwd` could still be opened.
    passwd: bool = false,
};

/// Enters the sandbox: after this it can't be undone. Never logs (it may be
/// called in a child before exec-like work); `check` reads the report.
pub fn enter() Report {
    var r: Report = .{};
    if (comptime !enabled) return r;
    const uid = linux.getuid();
    const gid = linux.getgid();
    // One call: the mount and network namespaces are made in the new user
    // namespace, so it owns them and their capabilities are ours.
    if (linux.errno(linux.unshare(linux.CLONE.NEWUSER | linux.CLONE.NEWNS | linux.CLONE.NEWNET)) != .SUCCESS) return r;
    r.user = true;
    r.mount = true;
    r.net = true;
    // Root inside it, whatever we are outside: the maps are written once.
    var map: [32]u8 = undefined;
    _ = writeText("/proc/self/setgroups", "deny");
    _ = writeText("/proc/self/uid_map", std.fmt.bufPrint(&map, "0 {d} 1", .{uid}) catch "0 0 1");
    _ = writeText("/proc/self/gid_map", std.fmt.bufPrint(&map, "0 {d} 1", .{gid}) catch "0 0 1");
    // A root of its own, empty: the files it had belong to the browser.
    var path: [64:0]u8 = undefined;
    const name = std.fmt.bufPrint(path[0..63], "/tmp/nanobrowser-sandbox-{d}", .{linux.getpid()}) catch return r;
    path[name.len] = 0;
    const root: [*:0]const u8 = path[0..name.len :0];
    const made = linux.errno(linux.mkdir(root, 0o700));
    if (made != .SUCCESS and made != .EXIST) return r;
    const dir = linux.openat(linux.AT.FDCWD, root, .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (linux.errno(dir) != .SUCCESS) return r;
    defer _ = linux.close(@intCast(dir));
    // Gone from the file system, kept by the descriptor: the root lasts as
    // long as the process, and leaves nothing behind.
    _ = linux.unlinkat(linux.AT.FDCWD, root, linux.AT.REMOVEDIR);
    if (linux.errno(linux.fchdir(@intCast(dir))) != .SUCCESS) return r;
    if (linux.errno(linux.chroot(".")) != .SUCCESS) return r;
    if (linux.errno(linux.chdir("/")) != .SUCCESS) return r;
    r.root = true;
    // Nothing new may gain privileges, and then: no sockets.
    if (linux.errno(linux.prctl(@intFromEnum(linux.PR.SET_NO_NEW_PRIVS), 1, 0, 0, 0)) != .SUCCESS) return r;
    var prog: SockFprog = .{ .len = filter.len, .filter = &filter };
    if (linux.errno(linux.prctl(@intFromEnum(linux.PR.SET_SECCOMP), linux.SECCOMP.MODE.FILTER, @intFromPtr(&prog), 0, 0)) == .SUCCESS) r.seccomp = true;
    r.limits = setLimits();
    return r;
}

fn setLimits() bool {
    var ok = true;
    ok = setLimit(.AS, address_space) and ok;
    ok = setLimit(.FSIZE, file_size) and ok;
    ok = setLimit(.CPU, cpu_seconds) and ok;
    return ok;
}

fn setLimit(resource: linux.rlimit_resource, value: u64) bool {
    const lim: linux.rlimit = .{ .cur = value, .max = value };
    return linux.errno(linux.setrlimit(resource, &lim)) == .SUCCESS;
}

/// What the process is capped at, read back from the kernel.
pub const Limits = struct { address_space: u64 = 0, file_size: u64 = 0, cpu_seconds: u64 = 0 };

pub fn readLimits() Limits {
    var out: Limits = .{};
    if (comptime !enabled) return out;
    var lim: linux.rlimit = undefined;
    if (linux.errno(linux.getrlimit(.AS, &lim)) == .SUCCESS) out.address_space = lim.cur;
    if (linux.errno(linux.getrlimit(.FSIZE, &lim)) == .SUCCESS) out.file_size = lim.cur;
    if (linux.errno(linux.getrlimit(.CPU, &lim)) == .SUCCESS) out.cpu_seconds = lim.cur;
    return out;
}

/// What the process can still reach: run after `enter`.
pub fn probe() Probe {
    var p: Probe = .{};
    if (comptime !enabled) return p;
    const s = linux.socket(linux.AF.INET, linux.SOCK.STREAM, 0);
    if (linux.errno(s) == .SUCCESS) {
        p.socket = true;
        _ = linux.close(@intCast(s));
    }
    const fd = linux.openat(linux.AT.FDCWD, "/etc/passwd", .{ .ACCMODE = .RDONLY }, 0);
    if (linux.errno(fd) == .SUCCESS) {
        p.passwd = true;
        _ = linux.close(@intCast(fd));
    }
    return p;
}

/// Enters, probes and says what happened: a warning for each thing that
/// stayed open, nothing when all is closed.
pub fn enterAndCheck() Report {
    const r = enter();
    if (comptime !enabled) return r;
    if (!r.user) {
        std.log.warn("sandbox: unshare is not permitted here; the renderer runs unsandboxed", .{});
        return r;
    }
    const p = probe();
    if (p.socket) std.log.warn("sandbox: a socket can still be made", .{});
    if (p.passwd) std.log.warn("sandbox: /etc/passwd can still be opened", .{});
    if (r.seccomp and r.root and !p.socket and !p.passwd) std.log.debug("sandbox: namespaces and seccomp in place, probe denied", .{});
    return r;
}

fn writeText(path: [*:0]const u8, text: []const u8) bool {
    const fd = linux.openat(linux.AT.FDCWD, path, .{ .ACCMODE = .WRONLY }, 0);
    if (linux.errno(fd) != .SUCCESS) return false;
    defer _ = linux.close(@intCast(fd));
    var off: usize = 0;
    while (off < text.len) {
        const n = linux.write(@intCast(fd), text.ptr + off, text.len - off);
        if (linux.errno(n) != .SUCCESS) return false;
        off += n;
    }
    return true;
}

// A classic BPF program for seccomp, as the kernel reads it.
const SockFilter = extern struct { code: u16, jt: u8, jf: u8, k: u32 };
const SockFprog = extern struct { len: u16, filter: [*]SockFilter };

const ld_w_abs = 0x20; // BPF_LD | BPF_W | BPF_ABS
const jmp_jeq_k = 0x15; // BPF_JMP | BPF_JEQ | BPF_K
const ret_k = 0x06; // BPF_RET | BPF_K

/// A syscall's number: a plain integer in 0.16, an enum in 0.17.
fn sysNumber(comptime call: anytype) u32 {
    return switch (@typeInfo(@TypeOf(call))) {
        .@"enum" => @intFromEnum(call),
        else => @intCast(call),
    };
}

const socket_nr = sysNumber(linux.SYS.socket);

/// The syscall number, then: a socket is refused, everything else goes.
/// (The kernel reads it but doesn't write it; the field is not const.)
var filter = [4]SockFilter{
    .{ .code = ld_w_abs, .jt = 0, .jf = 0, .k = 0 },
    // The target's number: 41 on x86_64, 198 on aarch64.
    .{ .code = jmp_jeq_k, .jt = 0, .jf = 1, .k = socket_nr },
    .{ .code = ret_k, .jt = 0, .jf = 0, .k = linux.SECCOMP.RET.ERRNO | @as(u32, @intCast(@intFromEnum(linux.E.PERM))) },
    .{ .code = ret_k, .jt = 0, .jf = 0, .k = linux.SECCOMP.RET.ALLOW },
};

test "the filter refuses a socket and lets the rest through" {
    if (comptime !enabled) return error.SkipZigTest;
    try std.testing.expectEqual(socket_nr, filter[1].k);
    try std.testing.expectEqual(@as(u32, linux.SECCOMP.RET.ALLOW), filter[3].k);
    try std.testing.expectEqual(@as(u32, linux.SECCOMP.RET.ERRNO | @as(u32, @intCast(@intFromEnum(linux.E.PERM)))), filter[2].k);
    // Equal falls to the deny, anything else skips it.
    try std.testing.expectEqual(@as(u8, 0), filter[1].jt);
    try std.testing.expectEqual(@as(u8, 1), filter[1].jf);
}
