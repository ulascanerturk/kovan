// The Markdown preview of the editor tab (ADR-0021, "Markdown önizlemesi").
//
// markdown-it renders the text, DOMPurify cleans the HTML (the page's CSP also refuses inline scripts),
// Monaco colours the code blocks. Local images are served only from the open Markdown files' folders
// through kovan-editor://local/; remote ones never load. Links are reported to Kovan, which decides.
(function () {
  "use strict";

  const imageExtensions = /\.(png|jpe?g|gif|svg|webp)$/i;

  /** GitHub-style heading ids, so `#section` links land. */
  function slug(text) {
    return text
      .trim()
      .toLocaleLowerCase()
      .replace(/[^\p{L}\p{N}\s-]/gu, "")
      .replace(/\s/g, "-");
  }

  function makeRenderer() {
    if (!window.markdownit) return null;
    const md = window.markdownit({ html: true, linkify: true, typographer: false });

    md.core.ruler.push("kovan_lines_ids_tasks", (state) => {
      const tokens = state.tokens;
      const used = new Map();
      for (let index = 0; index < tokens.length; index++) {
        const token = tokens[index];
        // The source line of every block, for scrolling the preview along with the editor.
        if (token.map && token.nesting !== -1 && token.type !== "inline") {
          token.attrSet("data-line", String(token.map[0]));
        }
        if (token.type === "heading_open" && tokens[index + 1]) {
          const base = slug(tokens[index + 1].content) || "section";
          const count = used.get(base) || 0;
          used.set(base, count + 1);
          token.attrSet("id", count ? `${base}-${count}` : base);
        }
        // Task lists: "- [ ] x" / "- [x] x" become a disabled check box.
        if (token.type === "inline" && tokens[index - 1] && tokens[index - 2]) {
          const paragraph = tokens[index - 1];
          const item = tokens[index - 2];
          const match = /^\[([ xX])\]\s/.exec(token.content);
          if (paragraph.type === "paragraph_open" && item.type === "list_item_open" && match) {
            const first = token.children && token.children[0];
            if (first && first.type === "text") {
              first.content = first.content.replace(/^\[[ xX]\]\s/, "");
              const box = new state.Token("html_inline", "", 0);
              box.content = `<input type="checkbox" disabled${match[1] === " " ? "" : " checked"}>`;
              token.children.unshift(box);
              item.attrJoin("class", "task-list-item");
            }
          }
        }
      }
    });
    return md;
  }

  /** `a/b/../c` → `a/c`; nil when it climbs above the root. */
  function normalize(path) {
    const parts = [];
    for (const part of path.split("/")) {
      if (part === "" || part === ".") continue;
      if (part === "..") {
        if (!parts.length) return null;
        parts.pop();
      } else {
        parts.push(part);
      }
    }
    return "/" + parts.join("/");
  }

  /** The kovan-editor:// address of a local image, or null for anything that is not one. */
  function localImage(src, directory) {
    if (!src || /^[a-z][a-z0-9+.-]*:/i.test(src) || src.startsWith("//")) return null;
    let path = src.split(/[?#]/)[0];
    try {
      path = decodeURIComponent(path);
    } catch (error) {
      return null;
    }
    const absolute = normalize(path.startsWith("/") ? path : directory + "/" + path);
    if (!absolute || !imageExtensions.test(absolute)) return null;
    return "kovan-editor://local" + absolute.split("/").map(encodeURIComponent).join("/");
  }

  /** Monaco's language id for a fence's info string (`ts`, `bash`, `swift`, …). */
  function fenceLanguage(info) {
    const name = (info || "").trim().split(/\s+/)[0].toLowerCase();
    if (!name || !window.monaco) return null;
    const shells = { sh: "shell", bash: "shell", zsh: "shell", fish: "shell", console: "shell" };
    if (shells[name]) return "shell";
    for (const language of monaco.languages.getLanguages()) {
      if (language.id === name) return language.id;
      if ((language.aliases || []).some((alias) => alias.toLowerCase() === name)) return language.id;
      if ((language.extensions || []).some((extension) => extension.toLowerCase() === "." + name)) return language.id;
    }
    return null;
  }

  function create(element, post) {
    const md = makeRenderer();

    /** A block's distance from the top of the preview's content. */
    function offsetOf(block) {
      return block.getBoundingClientRect().top - element.getBoundingClientRect().top + element.scrollTop;
    }
    let renderedVersion = null;
    let renderedId = null;

    element.addEventListener("click", (event) => {
      const link = event.target.closest && event.target.closest("a");
      if (!link || !element.contains(link)) return;
      event.preventDefault();
      const href = link.getAttribute("href") || "";
      if (href.startsWith("#")) {
        let target = null;
        try {
          target = element.ownerDocument.getElementById(decodeURIComponent(href.slice(1)));
        } catch (error) {
          target = null;
        }
        if (target && element.contains(target)) element.scrollTop = offsetOf(target) - 16;
        return;
      }
      if (href && renderedId) post({ type: "openLink", id: renderedId, href });
    });

    /** Renders a file's text; does nothing when that version is already shown. */
    function render(id, entry) {
      const version = entry.model.getAlternativeVersionId();
      if (renderedId === id && renderedVersion === version) return;
      renderedId = id;
      renderedVersion = version;
      if (!md || !window.DOMPurify) {
        element.textContent = entry.model.getValue();
        return;
      }
      const html = window.DOMPurify.sanitize(md.render(entry.model.getValue()), {
        FORBID_TAGS: ["style", "form", "iframe", "object", "embed"],
      });
      element.innerHTML = html;
      const directory = entry.path.replace(/\/[^/]*$/, "") || "/";
      for (const image of element.querySelectorAll("img")) {
        const source = image.getAttribute("src");
        const local = localImage(source, directory);
        if (local) {
          image.setAttribute("src", local);
        } else if (source && !source.startsWith("data:")) {
          // Remote images never load (Kovan makes no network calls): their text stands in.
          image.removeAttribute("src");
          image.classList.add("kovan-blocked");
          image.setAttribute("alt", image.getAttribute("alt") || source);
        }
      }
      for (const code of element.querySelectorAll("pre > code")) {
        const match = /(?:^|\s)language-(\S+)/.exec(code.className);
        const language = match && fenceLanguage(match[1]);
        if (!language) continue;
        const text = code.textContent;
        monaco.editor.colorize(text, language, { tabSize: 4 }).then((colored) => {
          if (code.isConnected && code.textContent === text) code.innerHTML = colored;
        });
      }
    }

    /** Scrolls so that the block of the given 0-based source line is at the top. */
    function scrollToLine(line) {
      let best = null;
      for (const block of element.querySelectorAll("[data-line]")) {
        const start = Number(block.getAttribute("data-line"));
        if (start <= line && (!best || start >= Number(best.getAttribute("data-line")))) best = block;
        if (start > line) break;
      }
      element.scrollTop = best ? offsetOf(best) - 16 : 0;
    }

    function forget() {
      renderedId = null;
      renderedVersion = null;
    }

    return { render, scrollToLine, forget };
  }

  window.kovanPreview = { create, slug, localImage, normalize };
})();
