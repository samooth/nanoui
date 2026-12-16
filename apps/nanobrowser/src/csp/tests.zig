//! CSP through a real page: a `<meta>` policy, what it holds back, and what
//! it lets through. Assertions read the page's title (set by its scripts)
//! rather than evaluating anything: the page's own policy would judge the
//! test's `eval` too.
const std = @import("std");
const nanoui = @import("nanoui");
const util = @import("../web/tests_util.zig");
const testing = std.testing;
const Run = util.Run;

fn openHtml(r: *Run, source: []const u8) !void {
    const gpa = testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try out.appendSlice(gpa, "data:text/html,");
    try util.appendEncoded(gpa, &out, source);
    r.open(out.items);
}

test "a meta policy: inline scripts need what it names" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'none'\"><title>csp</title><script>document.title='ran'</script>");
    try testing.expectEqualStrings("csp", r.page().title());
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'unsafe-inline'\"><title>csp</title><script>document.title='ran'</script>");
    try testing.expectEqualStrings("ran", r.page().title());
    // A nonce allows the one it is on, and nothing else.
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'nonce-a'\"><title>csp</title><script nonce=a>document.title='ran'</script><script>document.title='no'</script>");
    try testing.expectEqualStrings("ran", r.page().title());
    // The first policy stays: a meta adds one, it does not replace.
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'nonce-a'\"><meta http-equiv=Content-Security-Policy content=\"script-src 'unsafe-inline'\"><title>csp</title><script>document.title='ran'</script>");
    try testing.expectEqualStrings("csp", r.page().title());
}

test "a meta policy: eval needs 'unsafe-eval'" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'unsafe-inline'\"><title>csp</title><script>try { eval('1'); document.title='ok' } catch (e) { document.title = e.name }</script>");
    try testing.expectEqualStrings("EvalError", r.page().title());
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'unsafe-inline' 'unsafe-eval'\"><title>csp</title><script>try { eval('1'); document.title='ok' } catch (e) { document.title = e.name }</script>");
    try testing.expectEqualStrings("ok", r.page().title());
}

test "a meta policy: handlers and javascript: links are inline script" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    const page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src {s}\"><title>csp</title><button onclick=\"document.title='clicked'\">Press</button><a href=\"javascript:document.title='js'\">Go</a>";
    var buf: [512]u8 = undefined;
    try openHtml(&r, try std.fmt.bufPrint(&buf, page, .{"'none'"}));
    r.t.frame();
    try r.t.clickText("Press");
    r.t.frame();
    try testing.expectEqualStrings("csp", r.page().title());
    try r.t.clickText("Go");
    r.t.frame();
    try testing.expectEqualStrings("csp", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, page, .{"'unsafe-inline'"}));
    r.t.frame();
    try r.t.clickText("Press");
    r.t.frame();
    try testing.expectEqualStrings("clicked", r.page().title());
    try r.t.clickText("Go");
    r.t.frame();
    try testing.expectEqualStrings("js", r.page().title());
}

test "a meta policy: an external script needs its scheme" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    const page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src {s}\"><title>csp</title><script src=\"data:text/javascript,document.title='ext'\"></script>";
    var buf: [512]u8 = undefined;
    try openHtml(&r, try std.fmt.bufPrint(&buf, page, .{"'none'"}));
    try testing.expectEqualStrings("csp", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, page, .{"data:"}));
    try testing.expectEqualStrings("ext", r.page().title());
}

test "a meta policy: styles need what it names" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    var buf: [1024]u8 = undefined;
    // The style attribute.
    const attr_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"style-src {s}; script-src 'unsafe-inline'\"><title>csp</title><div id=d style=\"height:123px\"></div><script>document.title = getComputedStyle(d).height</script>";
    try openHtml(&r, try std.fmt.bufPrint(&buf, attr_page, .{"'none'"}));
    try testing.expectEqualStrings("0px", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, attr_page, .{"'unsafe-inline'"}));
    try testing.expectEqualStrings("123px", r.page().title());
    // A <style> element (inline) and a linked sheet (a URL).
    const sheet_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"style-src {s}; script-src 'unsafe-inline'\"><title>csp</title><style>#d{{height:55px}}</style><link rel=stylesheet href=\"data:text/css,%23d{{height:77px}}\"><div id=d></div><script>addEventListener('load', () => {{ document.title = getComputedStyle(d).height }})</script>";
    try openHtml(&r, try std.fmt.bufPrint(&buf, sheet_page, .{"'none'"}));
    try testing.expectEqualStrings("0px", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, sheet_page, .{"data:"}));
    try testing.expectEqualStrings("77px", r.page().title());
}

test "a meta policy: pictures and connections need what it names" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    var buf: [1024]u8 = undefined;
    const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAEklEQVR4nGNgYGD4z8DAwMAAAAkEAQHnHWSgAAAAAElFTkSuQmCC";
    const img_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"img-src {s}; script-src 'unsafe-inline'\"><title>csp</title><img id=i src=\"" ++ png ++ "\"><script>addEventListener('load', () => {{ const i = document.getElementById('i'); document.title = i.complete + ':' + i.naturalWidth }})</script>";
    // Blocked, it is a picture that failed; allowed, it has its size.
    try openHtml(&r, try std.fmt.bufPrint(&buf, img_page, .{"'none'"}));
    try testing.expectEqualStrings("true:0", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, img_page, .{"data:"}));
    try testing.expectEqualStrings("true:2", r.page().title());

    const conn_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"connect-src {s}; script-src 'unsafe-inline'\"><title>csp</title><script>fetch('data:text/plain,x').then(() => document.title = 'ok', e => document.title = e.name)</script>";
    try openHtml(&r, try std.fmt.bufPrint(&buf, conn_page, .{"'none'"}));
    // The fetch's promise settles a task later than the page's load.
    r.spin(0.05);
    try testing.expectEqualStrings("TypeError", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, conn_page, .{"data:"}));
    r.spin(0.05);
    try testing.expectEqualStrings("ok", r.page().title());
}

test "a meta policy: a srcdoc frame inherits it, and a worker does" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    // srcdoc has no document of its own to fetch: the policy of the page holds.
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'none'\"><title>csp</title><iframe srcdoc=\"&lt;script&gt;parent.document.title='ran'&lt;/script&gt;\"></iframe>");
    r.spin(0.05);
    try testing.expectEqualStrings("csp", r.page().title());
    try openHtml(&r, "<!doctype html><title>csp</title><iframe srcdoc=\"&lt;script&gt;parent.document.title='ran'&lt;/script&gt;\"></iframe>");
    r.spin(0.05);
    try testing.expectEqualStrings("ran", r.page().title());

    var buf: [512]u8 = undefined;
    const worker_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"worker-src {s}; script-src 'unsafe-inline'\"><title>csp</title><script>try {{ new Worker('data:text/javascript,1') }} catch (e) {{ document.title = e.name }}</script>";
    try openHtml(&r, try std.fmt.bufPrint(&buf, worker_page, .{"'none'"}));
    try testing.expectEqualStrings("SecurityError", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, worker_page, .{"data:"}));
    try testing.expectEqualStrings("csp", r.page().title());
}

test "a meta policy: 'strict-dynamic' trusts what a trusted script makes" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    // A parser-made script needs the nonce when 'strict-dynamic' is on.
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'strict-dynamic' 'nonce-a'\"><title>csp</title><script src=\"data:text/javascript,document.title='parser'\"></script>");
    try testing.expectEqualStrings("csp", r.page().title());
    // The nonced script may make one, which is trusted in turn.
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'strict-dynamic' 'nonce-a'\"><title>csp</title><script nonce=a>const s = document.createElement('script'); s.src = 'data:text/javascript,document.title=1'; document.body.appendChild(s)</script>");
    try testing.expectEqualStrings("1", r.page().title());
    // Without 'strict-dynamic' the made one is only as good as its URL.
    try openHtml(&r, "<!doctype html><meta http-equiv=Content-Security-Policy content=\"script-src 'nonce-a'\"><title>csp</title><script nonce=a>const s = document.createElement('script'); s.src = 'data:text/javascript,document.title=1'; document.body.appendChild(s)</script>");
    try testing.expectEqualStrings("csp", r.page().title());
}

test "a meta policy: base-uri and form-action" {
    var r: Run = undefined;
    try r.start();
    defer r.stop();
    var buf: [1024]u8 = undefined;
    // A <base> the policy forbids is ignored, and document.baseURI says so.
    const base_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"base-uri {s}; script-src 'unsafe-inline'\"><title>csp</title><base href=\"https://example.com/x/\"><script>document.title = document.baseURI.startsWith('data:') ? 'ignored' : document.baseURI</script>";
    try openHtml(&r, try std.fmt.bufPrint(&buf, base_page, .{"'none'"}));
    try testing.expectEqualStrings("ignored", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, base_page, .{"https://example.com"}));
    try testing.expectEqualStrings("https://example.com/x/", r.page().title());

    // A form goes where form-action allows, and nowhere else.
    const form_page = "<!doctype html><meta http-equiv=Content-Security-Policy content=\"form-action {s}; script-src 'unsafe-inline'\"><title>csp</title><form id=f action=\"data:text/html,<title>went</title>\"></form><script>document.getElementById('f').submit()</script>";
    try openHtml(&r, try std.fmt.bufPrint(&buf, form_page, .{"'none'"}));
    r.spin(0.05);
    try testing.expectEqualStrings("csp", r.page().title());
    try openHtml(&r, try std.fmt.bufPrint(&buf, form_page, .{"data:"}));
    r.spin(0.05);
    try testing.expectEqualStrings("went", r.page().title());
}
