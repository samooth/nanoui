//! The OpenGL renderer (3.3 core, or OpenGL ES 3 on Android), as
//! metal.zig draws: instanced quads in one draw, split by panes of glass,
//! each of which reads what was drawn before it. The frame is drawn into a
//! texture of the renderer's own (so that glass can read it), then copied
//! to the target framebuffer. A context must be current; `gl.load` (or
//! `gl.loadEs`) must have succeeded. OpenGL ES has no BGRA textures:
//! pictures go up as they are and the shaders read them swapped.
const std = @import("std");
const types = @import("types.zig");
const gpu = @import("gpu.zig");
const glass = @import("glass.zig");
const raster = @import("raster.zig");
const gl = @import("gl.zig");
const clock = @import("clock.zig");

const source = @embedFile("shader.glsl");
const stride = @sizeOf(gpu.Instance);

/// A texture and the framebuffer that draws into it.
const Target = struct {
    texture: u32 = 0,
    fbo: u32 = 0,
    /// The target's whole allocation; `rw` × `rh` of it is what was drawn.
    w: usize = 0,
    h: usize = 0,
    rw: usize = 0,
    rh: usize = 0,
    /// Where this target's (0, 0) sits in the frame, in pixels from its
    /// bottom left: groups render at their own rect, not the whole frame.
    ox: usize = 0,
    oy: usize = 0,

    /// At least `w` × `h` (exactly, when `exact`), made or remade.
    fn reserve(t: *Target, w: usize, h: usize, exact: bool, format: u32) void {
        const fits = if (exact) w == t.w and h == t.h else w <= t.w and h <= t.h;
        if (t.fbo != 0 and fits) return;
        t.deinit();
        t.w = if (exact) w else @max(w, t.w);
        t.h = if (exact) h else @max(h, t.h);
        const g = &gl.api;
        t.texture = newTexture(gl.RGBA8, @intCast(t.w), @intCast(t.h), format, null, gl.NEAREST);
        g.glGenFramebuffers(1, &t.fbo);
        g.glBindFramebuffer(gl.FRAMEBUFFER, t.fbo);
        g.glFramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t.texture, 0);
    }

    fn deinit(t: *Target) void {
        if (t.fbo != 0) gl.api.glDeleteFramebuffers(1, &t.fbo);
        if (t.texture != 0) gl.api.glDeleteTextures(1, &t.texture);
        t.fbo = 0;
        t.texture = 0;
    }
};

pub const Renderer = struct {
    /// OpenGL ES 3, not OpenGL 3.3.
    es: bool = false,
    /// Draw straight into the caller's framebuffer, skipping the
    /// intermediate FBO and its full-screen blit, unless the scene has
    /// glass (whose backdrop is read from that FBO). Window surfaces set
    /// this; a caller that reads the frame back (`read`) leaves it off.
    direct: bool = false,
    /// When above 0 and not drawing directly, the frame is blitted up to
    /// `size * present_scale`: the window's own scale, while the frame
    /// itself was drawn at a smaller raster scale.
    present_scale: f32 = 0,
    quad: u32,
    pane: u32,
    down: u32,
    blur: u32,
    glass_failed: bool = false,
    vao: u32 = 0,
    /// For passes, which read no instances.
    empty_vao: u32 = 0,
    vbo: u32 = 0,
    atlas: u32 = 0,
    atlas_size: u32 = 0,
    atlas_generation: u64 = std.math.maxInt(u64),
    images: u32 = 0,
    images_generation: u64 = std.math.maxInt(u64),
    frame: Target = .{},
    groups: std.ArrayList(Target) = .empty,
    group_texture: u32 = 0,
    /// The group layer's origin while its composite quad draws, in the
    /// parent's pixels: the shader reads the group from there.
    group_origin: [2]f32 = .{ 0, 0 },
    /// This frame's layer groups: how many, and the pixels they cover.
    stats_groups: usize = 0,
    stats_group_px: usize = 0,
    /// With `profile` (the Android debug build), each pane pass finished and
    /// timed: the downsampling, the blur, and the pane itself, in ms.
    profile: bool = false,
    dbg_down_ms: f64 = 0,
    dbg_blur_ms: f64 = 0,
    dbg_pane_ms: f64 = 0,
    /// A pane's backdrop ends in `a`; `b` holds the blur between passes.
    a: Target = .{},
    b: Target = .{},

    /// For OpenGL 3.3.
    pub fn init() !Renderer {
        return start(false);
    }

    /// For OpenGL ES 3.
    pub fn initEs() !Renderer {
        return start(true);
    }

    fn start(es: bool) !Renderer {
        const g = &gl.api;
        var r: Renderer = .{ .es = es, .quad = 0, .pane = 0, .down = 0, .blur = 0 };
        errdefer r.deinit();
        // Compile only the main quad program up front; Liquid Glass programs
        // are compiled lazily on the first glass pane (`ensureGlass`).
        r.quad = try program(es, "QUAD_VS", "QUAD_FS");
        g.glGenVertexArrays(1, &r.vao);
        g.glGenVertexArrays(1, &r.empty_vao);
        g.glGenBuffers(1, &r.vbo);
        g.glBindVertexArray(r.vao);
        g.glBindBuffer(gl.ARRAY_BUFFER, r.vbo);
        for (0..12) |k| {
            g.glEnableVertexAttribArray(@intCast(k));
            g.glVertexAttribDivisor(@intCast(k), 1);
        }
        // Until a picture comes, one transparent texel stands in.
        r.images = newTexture(gl.RGBA8, 1, 1, r.bgra(), &[4]u8{ 0, 0, 0, 0 }, gl.LINEAR);
        return r;
    }

    /// The longest side a texture may have here.
    pub fn maxTextureSide() u32 {
        var v: i32 = 0;
        gl.api.glGetIntegerv(0x0D33, &v); // GL_MAX_TEXTURE_SIZE
        return if (v > 0) @intCast(v) else 2048;
    }

    /// The format BGRA pixels go up as: OpenGL ES takes them for RGBA.
    fn bgra(r: *const Renderer) u32 {
        return if (r.es) gl.RGBA else gl.BGRA;
    }

    pub fn deinit(r: *Renderer) void {
        const g = &gl.api;
        for ([_]u32{ r.quad, r.pane, r.down, r.blur }) |p| if (p != 0) g.glDeleteProgram(p);
        if (r.vao != 0) g.glDeleteVertexArrays(1, &r.vao);
        if (r.empty_vao != 0) g.glDeleteVertexArrays(1, &r.empty_vao);
        if (r.vbo != 0) g.glDeleteBuffers(1, &r.vbo);
        for ([_]u32{ r.atlas, r.images }) |t| if (t != 0) g.glDeleteTextures(1, &t);
        r.frame.deinit();
        for (r.groups.items) |*group| group.deinit();
        r.groups.deinit(std.heap.page_allocator);
        r.a.deinit();
        r.b.deinit();
    }

    /// Brings the GPU's copies of the glyph and picture atlases up to date.
    pub fn sync(r: *Renderer, mask: raster.Mask, mask_generation: u64, pictures: raster.Pictures, pictures_generation: u64) void {
        const g = &gl.api;
        g.glPixelStorei(gl.UNPACK_ALIGNMENT, 1);
        if (mask.size > 0 and (mask_generation != r.atlas_generation or mask.size != r.atlas_size)) {
            const s: i32 = @intCast(mask.size);
            if (mask.size != r.atlas_size) {
                if (r.atlas != 0) g.glDeleteTextures(1, &r.atlas);
                r.atlas = newTexture(gl.R8, s, s, gl.RED, mask.pixels.ptr, gl.LINEAR);
                r.atlas_size = mask.size;
            } else {
                g.glBindTexture(gl.TEXTURE_2D, r.atlas);
                g.glTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, s, s, gl.RED, gl.UNSIGNED_BYTE, mask.pixels.ptr);
            }
            r.atlas_generation = mask_generation;
        }
        if (pictures.size > 0 and pictures_generation != r.images_generation) {
            const s: i32 = @intCast(pictures.size);
            g.glDeleteTextures(1, &r.images);
            r.images = newTexture(gl.RGBA8, s, s, r.bgra(), pictures.pixels.ptr, gl.LINEAR);
            r.images_generation = pictures_generation;
        }
    }

    /// Draws `instances` over `clear`, `size` points at `scale`, into the
    /// renderer's frame, then copies it to framebuffer `target`; with
    /// `direct` and no glass in the scene, straight into `target` instead
    /// (layer groups still render to their own FBOs and composite onto it).
    pub fn draw(r: *Renderer, instances: []const gpu.Instance, size: types.Size, scale: f32, clear: types.Color, target: u32, time: f64) void {
        const g = &gl.api;
        const w: usize = @intFromFloat(@max(1, @round(size.w * scale)));
        const h: usize = @intFromFloat(@max(1, @round(size.h * scale)));
        const plain = r.direct and blk: {
            for (instances) |i| if (i.kind == gpu.Kind.glass) break :blk false;
            break :blk true;
        };
        if (!plain) r.frame.reserve(w, h, true, r.bgra());
        r.frame.rw = w;
        r.frame.rh = h;
        for ([_]u32{ gl.DITHER, gl.SCISSOR_TEST, gl.DEPTH_TEST }) |cap| g.glDisable(cap);
        // OpenGL ES has no switch for it: its framebuffers aren't sRGB.
        if (!r.es) g.glDisable(gl.FRAMEBUFFER_SRGB);
        g.glBindFramebuffer(gl.FRAMEBUFFER, if (plain) target else r.frame.fbo);
        g.glViewport(0, 0, @intCast(w), @intCast(h));
        // Opaque, but a clear of nothing at all is kept (a transparent
        // window's, whose GL area has an alpha channel).
        g.glClearColor(clear.r, clear.g, clear.b, if (clear.a == 0) 0 else 1);
        g.glClear(gl.COLOR_BUFFER_BIT);
        if (instances.len > 0) {
            g.glBindBuffer(gl.ARRAY_BUFFER, r.vbo);
            g.glBufferData(gl.ARRAY_BUFFER, @intCast(instances.len * stride), instances.ptr, gl.STREAM_DRAW);
        }
        r.group_texture = 0;
        r.stats_groups = 0;
        r.stats_group_px = 0;
        r.dbg_down_ms = 0;
        r.dbg_blur_ms = 0;
        r.dbg_pane_ms = 0;
        if (plain) {
            // Groups composite onto the frame `drawSpan` believes is the
            // parent: the target itself, for this call only. The renderer's
            // own frame (and a later `read`) is untouched.
            const saved = r.frame;
            r.frame = .{ .fbo = target, .w = w, .h = h, .rw = w, .rh = h };
            r.drawSpan(instances, size, scale, 0, instances.len, 0, time, false);
            r.frame = saved;
            return;
        }
        r.drawSpan(instances, size, scale, 0, instances.len, 0, time, false);
        g.glBindFramebuffer(gl.READ_FRAMEBUFFER, r.frame.fbo);
        g.glBindFramebuffer(gl.DRAW_FRAMEBUFFER, target);
        // The window's size when the frame was drawn at a smaller raster
        // scale: scaled up, smoothly, by the blit itself.
        const tw: usize = if (r.present_scale > 0) @intFromFloat(@max(1, @round(size.w * r.present_scale))) else w;
        const th: usize = if (r.present_scale > 0) @intFromFloat(@max(1, @round(size.h * r.present_scale))) else h;
        g.glBlitFramebuffer(0, 0, @intCast(w), @intCast(h), 0, 0, @intCast(tw), @intCast(th), gl.COLOR_BUFFER_BIT, if (tw == w and th == h) gl.NEAREST else gl.LINEAR);
    }

    fn drawSpan(r: *Renderer, instances: []const gpu.Instance, size: types.Size, scale: f32, begin: usize, last: usize, depth: usize, time: f64, skip_glass: bool) void {
        const g = &gl.api;
        var first = begin;
        while (first < last) {
            var end = first;
            while (end < last and instances[end].kind != gpu.Kind.glass and instances[end].kind != gpu.Kind.layer_begin) end += 1;
            r.drawRange(r.quad, size, scale, first, end - first, time);
            if (end == last) break;
            if (instances[end].kind == gpu.Kind.glass) {
                if (!skip_glass) r.drawPane(instances, end, size, scale, time);
                first = end + 1;
                continue;
            }
            const close = gpu.groupEnd(instances[0..last], end) orelse break;
            const masked = instances[close].border_color[2] > 0 or instances[close].border_color[3] > 0;
            if (!masked) {
                var at = end + 1;
                while (at < close) : (at += 1) {
                    if (instances[at].kind == gpu.Kind.layer_begin) {
                        at = gpu.groupEnd(instances[0..close], at) orelse break;
                        continue;
                    }
                    if (instances[at].kind == gpu.Kind.glass) r.drawPane(instances, at, size, scale, time);
                }
            }
            while (r.groups.items.len <= depth) r.groups.append(std.heap.page_allocator, .{}) catch return;
            const parent = r.frame;
            const vw: i32 = @intFromFloat(@max(1, @round(size.w * scale)));
            const vh: i32 = @intFromFloat(@max(1, @round(size.h * scale)));
            var group = r.groups.items[depth];
            // Its own rect, unless it holds glass: a pane reads its
            // backdrop in the parent's coordinates, so that keeps them.
            var local: [4]usize = .{ 0, 0, parent.rw, parent.rh };
            if (!masked or !containsGlass(instances, end + 1, close)) {
                local = groupRegion(instances[end].rect, scale, parent, @intCast(vh)) orelse {
                    first = close + 1;
                    continue;
                };
            }
            const gw = local[2] - local[0];
            const gh = local[3] - local[1];
            r.stats_groups += 1;
            r.stats_group_px += gw * gh;
            group.reserve(gw, gh, false, r.bgra());
            group.rw = gw;
            group.rh = gh;
            group.ox = parent.ox + local[0];
            group.oy = parent.oy + local[1];
            r.frame = group;
            r.group_texture = 0;
            g.glActiveTexture(gl.TEXTURE0 + 2);
            g.glBindTexture(gl.TEXTURE_2D, 0);
            g.glBindFramebuffer(gl.FRAMEBUFFER, group.fbo);
            // The frame's pixels keep their own meaning: the group's
            // content lands at its rect by moving the viewport's origin.
            g.glViewport(-@as(i32, @intCast(group.ox)), -@as(i32, @intCast(group.oy)), vw, vh);
            g.glEnable(gl.SCISSOR_TEST);
            g.glScissor(0, 0, @intCast(gw), @intCast(gh));
            g.glClearColor(0, 0, 0, 0);
            g.glClear(gl.COLOR_BUFFER_BIT);
            g.glDisable(gl.SCISSOR_TEST);
            r.drawSpan(instances, size, scale, end + 1, close, depth + 1, time, !masked);
            r.groups.items[depth] = r.frame;
            r.frame = parent;
            g.glBindFramebuffer(gl.FRAMEBUFFER, parent.fbo);
            g.glViewport(-@as(i32, @intCast(parent.ox)), -@as(i32, @intCast(parent.oy)), vw, vh);
            r.group_texture = group.texture;
            r.group_origin = .{ @floatFromInt(local[0]), @floatFromInt(local[1]) };
            r.drawRange(r.quad, size, scale, close, 1, time);
            r.group_origin = .{ 0, 0 };
            r.group_texture = 0;
            first = close + 1;
        }
    }

    /// Whether instances [from, to) hold a glass pane, nested groups too.
    fn containsGlass(instances: []const gpu.Instance, from: usize, to: usize) bool {
        for (instances[from..to]) |i| {
            if (i.kind == gpu.Kind.glass) return true;
        }
        return false;
    }

    /// One edge of a rect in pixels, clamped to `hi`; `up` rounds it out.
    fn pxEdge(v: f32, hi: usize, up: bool) usize {
        const top: f32 = @floatFromInt(hi);
        const c = @min(@max(v, 0), top);
        if (c <= 0) return 0;
        return @min(@as(usize, @intFromFloat(if (up) @ceil(c) else @floor(c))), hi);
    }

    /// The pixels a group's rect covers in `parent` (bottom-up, local to
    /// it), clamped to what it drew; null when it covers none.
    fn groupRegion(rect: [4]f32, scale: f32, parent: Target, full_h: usize) ?[4]usize {
        const ox: f32 = @floatFromInt(parent.ox);
        const oy: f32 = @floatFromInt(parent.oy);
        const h: f32 = @floatFromInt(full_h);
        const x0 = rect[0] * scale - ox;
        const x1 = (rect[0] + rect[2]) * scale - ox;
        const y0 = h - (rect[1] + rect[3]) * scale - oy;
        const y1 = h - rect[1] * scale - oy;
        const r: [4]usize = .{ pxEdge(x0, parent.rw, false), pxEdge(y0, parent.rh, false), pxEdge(x1, parent.rw, true), pxEdge(y1, parent.rh, true) };
        if (r[2] <= r[0] or r[3] <= r[1]) return null;
        return r;
    }

    /// The last frame's pixels: BGRA, premultiplied, top row first.
    pub fn read(r: *Renderer, gpa: std.mem.Allocator) !gpu.Pixels {
        const g = &gl.api;
        const w = r.frame.w;
        const h = r.frame.h;
        const bytes = try gpa.alloc(u8, w * h * 4);
        errdefer gpa.free(bytes);
        const row = try gpa.alloc(u8, w * 4);
        defer gpa.free(row);
        g.glBindFramebuffer(gl.READ_FRAMEBUFFER, r.frame.fbo);
        g.glPixelStorei(gl.PACK_ALIGNMENT, 1);
        // OpenGL ES reads RGBA only: swapped back after.
        g.glReadPixels(0, 0, @intCast(w), @intCast(h), if (r.es) gl.RGBA else gl.BGRA, gl.UNSIGNED_BYTE, bytes.ptr);
        if (r.es) {
            var i: usize = 0;
            while (i < bytes.len) : (i += 4) std.mem.swap(u8, &bytes[i], &bytes[i + 2]);
        }
        // GL's rows go up from the bottom.
        for (0..h / 2) |y| {
            const top = bytes[y * w * 4 ..][0 .. w * 4];
            const bottom = bytes[(h - 1 - y) * w * 4 ..][0 .. w * 4];
            @memcpy(row, top);
            @memcpy(top, bottom);
            @memcpy(bottom, row);
        }
        return .{ .bytes = bytes, .width = w, .height = h };
    }

    /// Draws instances [first, first + count) with `prog`.
    fn drawRange(r: *Renderer, prog: u32, size: types.Size, scale: f32, first: usize, count: usize, time: f64) void {
        if (count == 0) return;
        const g = &gl.api;
        g.glUseProgram(prog);
        g.glUniform2f(g.glGetUniformLocation(prog, "viewport"), size.w, size.h);
        g.glUniform1f(g.glGetUniformLocation(prog, "scale"), scale);
        g.glUniform2f(g.glGetUniformLocation(prog, "group_origin"), r.group_origin[0], r.group_origin[1]);
        g.glUniform1f(g.glGetUniformLocation(prog, "time"), @floatCast(time));
        g.glBindVertexArray(r.vao);
        g.glBindBuffer(gl.ARRAY_BUFFER, r.vbo);
        // The instances from `first` on: rect, colors, uv, clip, then the
        // four floats after them.
        for (0..12) |k| g.glVertexAttribPointer(@intCast(k), 4, gl.FLOAT, 0, stride, first * stride + k * 16);
        g.glEnable(gl.BLEND);
        // Premultiplied alpha: one, one minus source alpha.
        g.glBlendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
        bindTexture(prog, "atlas", 0, r.atlas);
        bindTexture(prog, "images", 1, r.images);
        bindTexture(prog, "group_layer", 2, r.group_texture);
        g.glDrawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, @intCast(count));
    }

    fn ensureGlass(r: *Renderer) bool {
        if (r.pane != 0) return true;
        if (r.glass_failed) return false;
        const g = &gl.api;
        r.pane = program(r.es, "QUAD_VS", "GLASS_FS") catch {
            r.glass_failed = true;
            return false;
        };
        r.down = program(r.es, "PASS_VS", "DOWN_FS") catch {
            g.glDeleteProgram(r.pane);
            r.pane = 0;
            r.glass_failed = true;
            return false;
        };
        r.blur = program(r.es, "PASS_VS", "BLUR_FS") catch {
            g.glDeleteProgram(r.down);
            g.glDeleteProgram(r.pane);
            r.down = 0;
            r.pane = 0;
            r.glass_failed = true;
            return false;
        };
        return true;
    }

    /// Pane `at`: its backdrop from what was drawn, then the pane.
    fn drawPane(r: *Renderer, instances: []const gpu.Instance, at: usize, size: types.Size, scale: f32, time: f64) void {
        if (!r.ensureGlass()) return;
        const g = &gl.api;
        const b = glass.backdropFor(instances[at], scale, r.frame.rw, r.frame.rh) orelse return;
        const w: usize = @intCast(b.w);
        const h: usize = @intCast(b.h);
        r.a.reserve(w, h, false, r.bgra());
        r.b.reserve(w, h, false, r.bgra());
        g.glDisable(gl.BLEND);
        g.glBindVertexArray(r.empty_vao);
        g.glUseProgram(r.down);
        g.glUniform4i(g.glGetUniformLocation(r.down, "area"), b.area[0], b.area[1], b.area[2], b.area[3]);
        g.glUniform1i(g.glGetUniformLocation(r.down, "down"), b.down);
        g.glUniform1i(g.glGetUniformLocation(r.down, "frame_height"), @intCast(r.frame.rh));
        var t0: f64 = if (r.profile) clock.now() else 0;
        pass(r.down, r.frame.texture, &r.a, b, w, h);
        if (r.profile) {
            g.glFinish();
            const t1 = clock.now();
            r.dbg_down_ms += (t1 - t0) * 1000;
            t0 = t1;
        }
        if (b.sigma > 0) {
            g.glUseProgram(r.blur);
            g.glUniform1i(g.glGetUniformLocation(r.blur, "radius"), b.radius);
            g.glUniform1f(g.glGetUniformLocation(r.blur, "sigma"), b.sigma);
            g.glUniform4f(g.glGetUniformLocation(r.blur, "progressive"), b.progressive[0], b.progressive[1], b.progressive[2], 0);
            g.glUniform2i(g.glGetUniformLocation(r.blur, "dir"), 1, 0);
            pass(r.blur, r.a.texture, &r.b, b, w, h);
            g.glUniform2i(g.glGetUniformLocation(r.blur, "dir"), 0, 1);
            pass(r.blur, r.b.texture, &r.a, b, w, h);
        }
        if (r.profile) {
            g.glFinish();
            const t1 = clock.now();
            r.dbg_blur_ms += (t1 - t0) * 1000;
            t0 = t1;
        }
        g.glBindFramebuffer(gl.FRAMEBUFFER, r.frame.fbo);
        g.glViewport(0, 0, @intCast(r.frame.w), @intCast(r.frame.h));
        g.glUseProgram(r.pane);
        g.glUniform2f(g.glGetUniformLocation(r.pane, "origin"), @floatFromInt(b.area[0]), @floatFromInt(b.area[1]));
        g.glUniform2f(g.glGetUniformLocation(r.pane, "size"), @floatFromInt(b.w), @floatFromInt(b.h));
        g.glUniform1f(g.glGetUniformLocation(r.pane, "down"), @floatFromInt(b.down));
        bindTexture(r.pane, "backdrop", 2, r.a.texture);
        r.drawRange(r.pane, size, scale, at, 1, time);
        if (r.profile) {
            g.glFinish();
            r.dbg_pane_ms += (clock.now() - t0) * 1000;
        }
    }

    /// One pass of a pane's backdrop: `prog` reading `src` into `dst`'s
    /// first `w` × `h` texels.
    fn pass(prog: u32, src: u32, dst: *Target, b: glass.Backdrop, w: usize, h: usize) void {
        const g = &gl.api;
        g.glBindFramebuffer(gl.FRAMEBUFFER, dst.fbo);
        g.glViewport(0, 0, @intCast(w), @intCast(h));
        g.glUniform2i(g.glGetUniformLocation(prog, "size"), b.w, b.h);
        // The frame (averaging) or the last pass (blurring).
        bindTexture(prog, "frame", 0, src);
        bindTexture(prog, "src", 0, src);
        g.glDrawArrays(gl.TRIANGLES, 0, 3);
    }
};

fn bindTexture(prog: u32, name: [*:0]const u8, unit: u32, texture: u32) void {
    const g = &gl.api;
    const at = g.glGetUniformLocation(prog, name);
    if (at < 0) return;
    g.glActiveTexture(gl.TEXTURE0 + unit);
    g.glBindTexture(gl.TEXTURE_2D, texture);
    g.glUniform1i(at, @intCast(unit));
}

fn newTexture(internal: i32, w: i32, h: i32, format: u32, data: ?*const anyopaque, filter: i32) u32 {
    const g = &gl.api;
    var t: u32 = 0;
    g.glGenTextures(1, &t);
    g.glBindTexture(gl.TEXTURE_2D, t);
    g.glTexImage2D(gl.TEXTURE_2D, 0, internal, w, h, 0, format, gl.UNSIGNED_BYTE, data);
    g.glTexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter);
    g.glTexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter);
    g.glTexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    g.glTexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    return t;
}

/// A program of `source`'s two stages, by their defines.
fn program(es: bool, comptime vs: []const u8, comptime fs: []const u8) !u32 {
    const g = &gl.api;
    const v = try shader(es, gl.VERTEX_SHADER, vs);
    defer g.glDeleteShader(v);
    const f = try shader(es, gl.FRAGMENT_SHADER, fs);
    defer g.glDeleteShader(f);
    const p = g.glCreateProgram();
    g.glAttachShader(p, v);
    g.glAttachShader(p, f);
    g.glLinkProgram(p);
    var ok: i32 = 0;
    g.glGetProgramiv(p, gl.LINK_STATUS, &ok);
    if (ok == 0) {
        var log: [2048]u8 = undefined;
        var len: i32 = 0;
        g.glGetProgramInfoLog(p, log.len, &len, &log);
        std.log.err("nanoui: OpenGL {s}+{s}: {s}", .{ vs, fs, log[0..@intCast(len)] });
        g.glDeleteProgram(p);
        return error.ShaderLink;
    }
    return p;
}

fn shader(es: bool, kind: u32, comptime define: []const u8) !u32 {
    const g = &gl.api;
    const s = g.glCreateShader(kind);
    const text = if (es)
        "#version 300 es\nprecision highp float;\nprecision highp int;\nprecision highp sampler2D;\n#define " ++ define ++ "\n" ++ source
    else
        "#version 330 core\n#define " ++ define ++ "\n" ++ source;
    const ptrs = [1][*]const u8{text.ptr};
    const lens = [1]i32{@intCast(text.len)};
    g.glShaderSource(s, 1, &ptrs, &lens);
    g.glCompileShader(s);
    var ok: i32 = 0;
    g.glGetShaderiv(s, gl.COMPILE_STATUS, &ok);
    if (ok == 0) {
        var log: [2048]u8 = undefined;
        var len: i32 = 0;
        g.glGetShaderInfoLog(s, log.len, &len, &log);
        std.log.err("nanoui: OpenGL {s}: {s}", .{ define, log[0..@intCast(len)] });
        g.glDeleteShader(s);
        return error.ShaderCompile;
    }
    return s;
}
