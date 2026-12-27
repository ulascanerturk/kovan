// The console record of the browser pane, first half (ADR-0039). Kovan runs it in the page's own world as a
// document starts: it passes what the page writes to its console on as a DOM event and calls the console as
// before. It calls nothing of the app, and it does nothing on a page that is not served from this computer.
(function () {
    "use strict";
    const host = location.hostname.replace(/^\[|\]$/g, "").toLowerCase();
    if (!/^(localhost|.+\.localhost|127(\.\d{1,3}){3}|0\.0\.0\.0|::1?)$/.test(host)) return;
    const MAX_TEXT = 500;
    const MAX_NODES = 200;
    let busy = false;

    function textOf(value) {
        if (typeof value === "string") return value;
        if (value instanceof Error) return String(value);
        if (value && typeof value === "object") {
            // A large object is not worth walking for one line.
            let nodes = 0;
            try {
                const json = JSON.stringify(value, function (_, inner) { return ++nodes > MAX_NODES ? undefined : inner; });
                if (json !== undefined) return json;
            } catch (error) { /* circular, or a getter that throws */ }
        }
        try { return String(value); } catch (error) { return "?"; }
    }

    ["debug", "log", "info", "warn", "error"].forEach(function (level) {
        const original = console[level];
        if (typeof original !== "function") return;
        console[level] = function () {
            // A listener of the page's that logs again must not come round.
            if (!busy) {
                busy = true;
                try {
                    const text = Array.from(arguments, textOf).join(" ").slice(0, MAX_TEXT);
                    window.dispatchEvent(new CustomEvent("kovan-console", { detail: level + "\n" + text }));
                } catch (error) { /* the page's console works on */ }
                busy = false;
            }
            return original.apply(this, arguments);
        };
    });
})();
