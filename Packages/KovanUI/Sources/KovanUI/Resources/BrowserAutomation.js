// The automation script of the browser pane (ADR-0029). Kovan evaluates it in a content world of its
// own: the page's scripts cannot see or change it, and it calls nothing of the app. One entry point,
// `kovanAutomation(action, payload)`, with the actions `snapshot`, `click`, `fill` and `probe`.
// The answer is a plain object; texts arrive as arguments and are never evaluated.
function kovanAutomation(action, payload) {
    "use strict";
    const MAX_LINES = 1500;
    const MAX_NAME = 120;
    const MAX_TEXT = 200;
    const MAX_OPTIONS = 12;
    const state = (globalThis.__kovan = globalThis.__kovan || { refs: new Map(), next: 1 });

    const NAMED_BY_CONTENT = new Set([
        "link", "button", "heading", "tab", "menuitem", "menuitemcheckbox", "menuitemradio", "option", "treeitem",
        "switch",
    ]);
    const INTERACTIVE = new Set([
        "link", "button", "textbox", "searchbox", "checkbox", "radio", "combobox", "listbox", "slider", "spinbutton",
        "switch", "tab", "menuitem", "menuitemcheckbox", "menuitemradio", "option", "treeitem", "clickable",
    ]);
    const SKIPPED = new Set(["script", "style", "noscript", "template", "head", "meta", "link", "title", "svg", "canvas"]);
    const LANDMARKS = {
        nav: "navigation", main: "main", header: "banner", footer: "contentinfo", aside: "complementary",
        form: "form", dialog: "dialog", ul: "list", ol: "list", li: "listitem", table: "table", tr: "row",
        td: "cell", th: "columnheader", img: "img", iframe: "iframe", progress: "progressbar", summary: "button",
        button: "button", textarea: "textbox", option: "option",
    };

    function clean(text, limit) {
        const flat = String(text == null ? "" : text).replace(/\s+/g, " ").trim();
        return flat.length > limit ? flat.slice(0, limit - 1) + "…" : flat;
    }

    function quote(text) {
        return '"' + text.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';
    }

    function isHidden(element) {
        if (element.hidden || element.getAttribute("aria-hidden") === "true") return true;
        const style = getComputedStyle(element);
        return style.display === "none" || style.visibility === "hidden" || style.visibility === "collapse";
    }

    function isDisabled(element) {
        return element.disabled === true || element.getAttribute("aria-disabled") === "true";
    }

    function inputType(element) {
        return (element.getAttribute("type") || "text").toLowerCase();
    }

    function roleOf(element) {
        const explicit = (element.getAttribute("role") || "").trim().split(/\s+/)[0];
        if (explicit) return explicit === "presentation" || explicit === "none" ? null : explicit;
        const tag = element.localName;
        if (tag === "a") return element.hasAttribute("href") ? "link" : null;
        if (/^h[1-6]$/.test(tag)) return "heading";
        if (tag === "select") return element.multiple ? "listbox" : "combobox";
        if (tag === "input") {
            const type = inputType(element);
            if (type === "hidden") return null;
            if (type === "checkbox" || type === "radio") return type;
            if (type === "button" || type === "submit" || type === "reset" || type === "image") return "button";
            if (type === "range") return "slider";
            if (type === "search") return "searchbox";
            if (type === "number") return "spinbutton";
            return "textbox";
        }
        if (Object.prototype.hasOwnProperty.call(LANDMARKS, tag)) return LANDMARKS[tag];
        if (element.isContentEditable && !(element.parentElement && element.parentElement.isContentEditable)) {
            return "textbox";
        }
        return null;
    }

    // An element without a role that still takes clicks: an inline handler, a tab stop, or the outermost
    // element drawn with the pointing hand.
    function isClickable(element) {
        if (element.hasAttribute("onclick")) return true;
        if (element.hasAttribute("tabindex") && element.tabIndex >= 0) return true;
        if (getComputedStyle(element).cursor !== "pointer") return false;
        const parent = element.parentElement;
        return !parent || getComputedStyle(parent).cursor !== "pointer";
    }

    function nameOf(element, role) {
        const label = element.getAttribute("aria-label");
        if (label && clean(label, MAX_NAME)) return clean(label, MAX_NAME);
        const labelledBy = element.getAttribute("aria-labelledby");
        if (labelledBy) {
            const text = labelledBy.split(/\s+/).map(function (id) {
                const node = element.ownerDocument.getElementById(id);
                return node ? node.textContent : "";
            }).join(" ");
            if (clean(text, MAX_NAME)) return clean(text, MAX_NAME);
        }
        const tag = element.localName;
        if (tag === "input" || tag === "textarea" || tag === "select") {
            if (tag === "input" && role === "button") return clean(element.value || inputType(element), MAX_NAME);
            if (element.labels && element.labels.length) {
                return clean(Array.from(element.labels).map(function (node) { return node.textContent; }).join(" "), MAX_NAME);
            }
            return clean(
                element.getAttribute("placeholder") || element.getAttribute("title") || element.getAttribute("name") || "",
                MAX_NAME);
        }
        if (tag === "img") return clean(element.getAttribute("alt") || element.getAttribute("title") || "", MAX_NAME);
        if (NAMED_BY_CONTENT.has(role)) {
            const text = clean(element.textContent, MAX_NAME);
            if (text) return text;
            // A link or a button that is only a picture is named by the picture.
            const picture = element.querySelector("img[alt], [aria-label], [title]");
            if (picture) {
                return clean(
                    picture.getAttribute("alt") || picture.getAttribute("aria-label") || picture.getAttribute("title") || "",
                    MAX_NAME);
            }
        }
        return clean(element.getAttribute("title") || "", MAX_NAME);
    }

    function describe(element, role) {
        const parts = [];
        const tag = element.localName;
        if (role === "heading") {
            const level = /^h[1-6]$/.test(tag) ? tag.slice(1) : element.getAttribute("aria-level");
            if (level) parts.push("[level=" + level + "]");
        }
        if (role === "checkbox" || role === "radio" || role === "switch") {
            const checked = tag === "input" ? element.checked : element.getAttribute("aria-checked") === "true";
            if (checked) parts.push("[checked]");
        }
        if (element.getAttribute("aria-expanded") === "true") parts.push("[expanded]");
        if (element.getAttribute("aria-selected") === "true") parts.push("[selected]");
        if (element.required === true) parts.push("[required]");
        if (isDisabled(element)) parts.push("[disabled]");
        if (tag === "input" || tag === "textarea") {
            if (role === "textbox" || role === "searchbox" || role === "spinbutton" || role === "slider") {
                // The value of a password field is never read.
                if (tag === "input" && inputType(element) === "password") {
                    parts.push("[password]");
                } else if (element.value) {
                    parts.push("value=" + quote(clean(element.value, MAX_TEXT)));
                }
            }
        } else if (tag === "select") {
            const chosen = Array.from(element.selectedOptions).map(function (option) { return clean(option.textContent, 60); });
            if (chosen.length) parts.push("value=" + quote(chosen.join(", ")));
            const options = Array.from(element.options).slice(0, MAX_OPTIONS).map(function (option) {
                return quote(clean(option.textContent, 60));
            });
            if (options.length) {
                parts.push("options=[" + options.join(" ") + (element.options.length > MAX_OPTIONS ? " …" : "") + "]");
            }
        } else if (role === "textbox" && element.isContentEditable) {
            const text = clean(element.textContent, MAX_TEXT);
            if (text) parts.push("value=" + quote(text));
        }
        if (role === "link" || role === "iframe") {
            const target = element.getAttribute(role === "link" ? "href" : "src");
            if (target) parts.push("→ " + clean(target, MAX_NAME));
        }
        return parts;
    }

    function childrenOf(element) {
        if (element.shadowRoot) return element.shadowRoot.childNodes;
        if (element.localName === "slot") {
            const assigned = element.assignedNodes({ flatten: true });
            if (assigned.length) return assigned;
        }
        return element.childNodes;
    }

    function snapshot() {
        state.refs = new Map();
        state.next = 1;
        const lines = [];
        let truncated = false;
        let lastText = null;

        function push(depth, text) {
            if (lines.length >= MAX_LINES) {
                truncated = true;
                return false;
            }
            lines.push("  ".repeat(depth) + "- " + text);
            return true;
        }

        function pushText(depth, text) {
            // Pieces of one run of text — a sentence across <b> and <span> — become one line.
            if (lastText && lastText.depth === depth && lastText.index === lines.length - 1
                && lastText.text.length + text.length < MAX_TEXT) {
                lastText.text += " " + text;
                lines[lastText.index] = "  ".repeat(depth) + "- text " + quote(lastText.text);
                return;
            }
            const cut = clean(text, MAX_TEXT);
            if (push(depth, "text " + quote(cut))) lastText = { depth: depth, index: lines.length - 1, text: cut };
        }

        function walk(node, depth, silent) {
            if (truncated) return;
            if (node.nodeType === Node.TEXT_NODE) {
                const text = clean(node.nodeValue, MAX_TEXT);
                if (text && !silent) pushText(depth, text);
                return;
            }
            if (node.nodeType !== Node.ELEMENT_NODE) return;
            const tag = node.localName;
            if (SKIPPED.has(tag) || isHidden(node)) return;
            if (tag === "br") {
                lastText = null;
                return;
            }
            let role = roleOf(node);
            if (!role && isClickable(node)) role = "clickable";
            if (!role) {
                // A label names its control; its words are not repeated as text.
                const labels = tag === "label" && node.control;
                childrenOf(node).forEach(function (child) {
                    // Of a closed <details> only its summary shows.
                    if (tag === "details" && !node.open && child.localName !== "summary") return;
                    walk(child, depth, silent || labels);
                });
                return;
            }
            const parts = [role];
            const name = nameOf(node, role);
            if (name) parts.push(quote(name));
            if (INTERACTIVE.has(role)) {
                const ref = "e" + state.next++;
                state.refs.set(ref, node);
                parts.push("[ref=" + ref + "]");
            }
            if (!push(depth, parts.concat(describe(node, role)).join(" "))) return;
            lastText = null;
            // What is named by its content, a field and a frame are leaves.
            const leaf = NAMED_BY_CONTENT.has(role) || role === "iframe" || role === "img"
                || tag === "input" || tag === "textarea" || tag === "select" || node.isContentEditable;
            if (!leaf) childrenOf(node).forEach(function (child) { walk(child, depth + 1, silent); });
            lastText = null;
        }

        if (document.body) walk(document.body, 0, false);
        return { ok: true, snapshot: lines.join("\n"), truncated: truncated, url: location.href, title: document.title };
    }

    function resolve(ref) {
        const element = state.refs.get(ref);
        return element && element.isConnected ? element : null;
    }

    function refused(code, message) {
        return { ok: false, code: code, message: message };
    }

    function missing(ref) {
        return refused("noSuchElement", "no element " + ref + " on the page as it is now; take a new snapshot");
    }

    function click(ref) {
        const element = resolve(ref);
        if (!element) return missing(ref);
        if (isDisabled(element)) return refused("unavailable", "the element is disabled");
        element.scrollIntoView({ block: "center", inline: "center" });
        const options = { bubbles: true, cancelable: true, composed: true, button: 0 };
        element.dispatchEvent(new PointerEvent("pointerdown", options));
        element.dispatchEvent(new MouseEvent("mousedown", options));
        if (typeof element.focus === "function") element.focus({ preventScroll: true });
        element.dispatchEvent(new PointerEvent("pointerup", options));
        element.dispatchEvent(new MouseEvent("mouseup", options));
        element.click();
        return { ok: true };
    }

    function fill(ref, text, submit) {
        const element = resolve(ref);
        if (!element) return missing(ref);
        if (isDisabled(element) || element.readOnly === true) return refused("unavailable", "the field cannot be changed");
        const tag = element.localName;
        if (tag === "select") {
            const wanted = clean(text, 200).toLowerCase();
            const option = Array.from(element.options).find(function (candidate) {
                return candidate.value === text || clean(candidate.textContent, 200).toLowerCase() === wanted;
            });
            if (!option) return refused("badRequest", "no such option; see options=[…] in the snapshot");
            element.value = option.value;
        } else if (tag === "input" || tag === "textarea") {
            const type = tag === "input" ? inputType(element) : "text";
            if (["checkbox", "radio", "button", "submit", "reset", "image", "file", "hidden"].indexOf(type) >= 0) {
                return refused("badRequest", "a " + type + " is not filled; click it instead");
            }
            element.focus({ preventScroll: true });
            element.value = text;
        } else if (element.isContentEditable) {
            element.focus({ preventScroll: true });
            element.textContent = text;
        } else {
            return refused("badRequest", "the element is not a field");
        }
        element.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true, inputType: "insertText", data: text }));
        element.dispatchEvent(new Event("change", { bubbles: true }));
        if (submit) {
            const form = element.form || element.closest("form");
            if (form && typeof form.requestSubmit === "function") {
                // A form that would not be sent says why, instead of nothing happening.
                if (!form.noValidate && !form.checkValidity()) {
                    const invalid = form.querySelector(":invalid");
                    const reason = invalid && invalid.validationMessage ? ": " + clean(invalid.validationMessage, MAX_NAME) : "";
                    return refused("unavailable", "the form does not accept its values" + reason);
                }
                form.requestSubmit();
            } else {
                const key = { bubbles: true, cancelable: true, key: "Enter", code: "Enter", keyCode: 13, which: 13 };
                element.dispatchEvent(new KeyboardEvent("keydown", key));
                element.dispatchEvent(new KeyboardEvent("keyup", key));
            }
        }
        return { ok: true };
    }

    function probe(kind, value) {
        if (kind === "url") return { ok: true, met: location.href.indexOf(value) >= 0 };
        if (kind === "loaded") return { ok: true, met: document.readyState === "complete" };
        const shown = document.body ? document.body.innerText.indexOf(value) >= 0 : false;
        return { ok: true, met: kind === "gone" ? !shown : shown };
    }

    // Kovan checked that the page is served from the user's own computer and says which host it saw. A
    // document of another host — the page navigated in between — is not read and not touched.
    const here = location.hostname.replace(/^\[|\]$/g, "").toLowerCase();
    if (String(payload.expectedHost || "") !== here || String(payload.expectedPort || "") !== location.port) {
        return refused("unavailable", "the page changed to another site; kovan browser works on local pages only");
    }

    switch (action) {
    case "snapshot": return snapshot();
    case "click": return click(String(payload.ref));
    case "fill": return fill(String(payload.ref), String(payload.text), payload.submit === "1");
    case "probe": return probe(String(payload.kind), String(payload.value || ""));
    default: return refused("badRequest", "unknown action");
    }
}
