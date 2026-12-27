// The console record of the browser pane, second half (ADR-0039). Kovan runs it in its own content world as a
// document starts: it keeps the lines the first half passes on and the page's uncaught errors, in memory and
// for this document only. The automation script reads them when `kovan browser console` asks; nothing is
// sent anywhere. The page can write what it likes here: the lines are content, never trusted.
(function () {
    "use strict";
    const host = location.hostname.replace(/^\[|\]$/g, "").toLowerCase();
    if (!/^(localhost|.+\.localhost|127(\.\d{1,3}){3}|0\.0\.0\.0|::1?)$/.test(host)) return;
    const MAX_LINES = 200;
    const MAX_TEXT = 500;
    const record = (globalThis.__kovanConsole = { lines: [], errors: 0, dropped: 0 });

    function keep(level, text) {
        if (level === "error") record.errors += 1;
        record.lines.push("[" + level + "] " + String(text).replace(/\s+/g, " ").trim().slice(0, MAX_TEXT));
        if (record.lines.length > MAX_LINES) {
            record.lines.shift();
            record.dropped += 1;
        }
    }

    window.addEventListener("kovan-console", function (event) {
        const detail = String(event.detail || "");
        const cut = detail.indexOf("\n");
        const level = detail.slice(0, cut);
        keep(["debug", "log", "info", "warn", "error"].indexOf(level) >= 0 ? level : "log", detail.slice(cut + 1));
    });
    // Captured: a picture or a script that does not load reports to its element only.
    window.addEventListener("error", function (event) {
        if (event.message) {
            const place = event.filename ? " (" + event.filename + ":" + event.lineno + ")" : "";
            keep("error", "uncaught " + event.message + place);
        } else if (event.target && event.target !== window) {
            keep("error", "not loaded: <" + event.target.localName + "> " + (event.target.src || event.target.href || ""));
        }
    }, true);
    window.addEventListener("unhandledrejection", function (event) {
        keep("error", "unhandled rejection: " + String(event.reason));
    });
})();
