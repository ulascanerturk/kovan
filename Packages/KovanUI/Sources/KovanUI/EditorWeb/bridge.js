// The bridge between Kovan (EditorWebHost) and Monaco (ADR-0021, design §15.9).
//
// One editor, one Monaco model per open file. Swift calls `window.kovan.*` through callAsyncJavaScript
// with the text as an argument; this page answers through the `kovan` message handler. Nothing here
// reaches the network: the page only loads files of KovanUI's bundle through kovan-editor://.
(function () {
  "use strict";

  const post = (message) => {
    const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kovan;
    if (handler) handler.postMessage(message);
  };

  /** id → { model, savedVersion, dirty, viewState, language } */
  const documents = new Map();
  let editor = null;
  let current = null;
  let cursorTimer = null;
  let previewTimer = null;
  const preview = window.kovanPreview.create(window.document.getElementById("preview"), post);

  // Names Monaco has no language for, mapped to the closest one it has.
  const extraExtensions = {
    ".toml": "ini",
    ".conf": "ini",
    ".env": "ini",
    ".editorconfig": "ini",
    ".jsonc": "json",
    ".json5": "json",
    ".xcstrings": "json",
    ".plist": "xml",
    ".entitlements": "xml",
    ".xcconfig": "ini",
    ".zsh": "shell",
    ".bash": "shell",
    ".fish": "shell",
    ".zshrc": "shell",
    ".bashrc": "shell",
    ".profile": "shell",
    ".mjs": "javascript",
    ".cjs": "javascript",
    ".mts": "typescript",
    ".cts": "typescript",
    ".h": "cpp",
    ".m": "objective-c",
    ".mm": "objective-c",
  };
  const extraFilenames = {
    "Makefile": "shell",
    "Gemfile": "ruby",
    "Podfile": "ruby",
    "Brewfile": "ruby",
    "Package.resolved": "json",
    ".gitignore": "plaintext",
  };

  /** The Monaco language of a file, from its name: exact file names first, then the longest extension. */
  function languageFor(path) {
    const name = path.split("/").pop() || path;
    const lower = name.toLowerCase();
    if (extraFilenames[name]) return extraFilenames[name];
    let best = null;
    let bestLength = 0;
    for (const language of monaco.languages.getLanguages()) {
      if ((language.filenames || []).some((candidate) => candidate === name || candidate.toLowerCase() === lower)) {
        return language.id;
      }
      for (const extension of language.extensions || []) {
        const ext = extension.toLowerCase();
        if (lower.endsWith(ext) && ext.length > bestLength) {
          best = language.id;
          bestLength = ext.length;
        }
      }
    }
    for (const ext of Object.keys(extraExtensions)) {
      if ((lower.endsWith(ext) || lower === ext.slice(1)) && ext.length > bestLength) {
        best = extraExtensions[ext];
        bestLength = ext.length;
      }
    }
    return best || "plaintext";
  }

  function languageName(id) {
    const language = monaco.languages.getLanguages().find((candidate) => candidate.id === id);
    return (language && language.aliases && language.aliases[0]) || id;
  }

  function updateDirty(id) {
    const entry = documents.get(id);
    if (!entry) return;
    const dirty = entry.model.getAlternativeVersionId() !== entry.savedVersion;
    if (dirty !== entry.dirty) {
      entry.dirty = dirty;
      post({ type: "dirty", id, dirty });
    }
  }

  function postCursor() {
    cursorTimer = null;
    if (!editor || !current) return;
    const position = editor.getPosition();
    if (position) post({ type: "cursor", id: current, line: position.lineNumber, column: position.column });
  }

  function save(id) {
    const entry = documents.get(id);
    if (!entry) return;
    post({
      type: "save",
      id,
      text: entry.model.getValue(),
      version: entry.model.getAlternativeVersionId(),
    });
  }

  /** Shows the mode of the file in front (editor, split, preview) and renders its preview when shown. */
  function applyMode() {
    const entry = current && documents.get(current);
    const mode = (entry && entry.mode) || "editor";
    window.document.body.className = "mode-" + mode;
    if (entry && mode !== "editor") {
      preview.render(current, entry);
      if (mode === "split") syncPreview();
    }
  }

  /** In the split mode the preview follows the editor's top line. */
  function syncPreview() {
    const entry = current && documents.get(current);
    if (!editor || !entry || entry.mode !== "split") return;
    const ranges = editor.getVisibleRanges();
    if (ranges.length) preview.scrollToLine(ranges[0].startLineNumber - 1);
  }

  function schedulePreview(id) {
    const entry = documents.get(id);
    if (id !== current || !entry || entry.mode === "editor") return;
    clearTimeout(previewTimer);
    previewTimer = setTimeout(() => {
      if (current === id && documents.has(id)) {
        preview.render(id, entry);
        syncPreview();
      }
    }, 150);
  }

  function wordWrapFor(language) {
    return language === "markdown" || language === "mdx" || language === "plaintext" ? "on" : "off";
  }

  // The editor's own actions behind the find commands of the Edit menu.
  const findActions = {
    show: "actions.find",
    next: "editor.action.nextMatchFindAction",
    previous: "editor.action.previousMatchFindAction",
    useSelection: "actions.findWithSelection",
  };

  // ⌘F, ⌘G and ⇧⌘G pressed while the editor does not have the keyboard (the preview has it, or
  // nothing in the page): Swift decides, because a preview-only file gets its text back first. With
  // the keyboard in the editor or in its find box the keys are the editor's own.
  window.addEventListener(
    "keydown",
    (event) => {
      if (!event.metaKey || event.ctrlKey || event.altKey) return;
      const key = (event.key || "").toLowerCase();
      let action = null;
      if (key === "f" && !event.shiftKey) action = "show";
      else if (key === "g") action = event.shiftKey ? "previous" : "next";
      if (!action || !editor || !current) return;
      // Where the keyboard is, read from the document: the editor's own focus state follows focus
      // events, which do not arrive while the window is not the key one.
      const active = window.document.activeElement;
      if (active && window.document.getElementById("editor").contains(active)) return;
      event.preventDefault();
      event.stopPropagation();
      post({ type: "find", action });
    },
    true,
  );

  window.kovan = {
    /** Applies the colours of Kovan's design tokens (a theme change calls it again) and the editor font size. */
    configure(theme, tokens, isDark, fontSize) {
      const root = window.document.documentElement;
      for (const [name, value] of Object.entries(tokens)) root.style.setProperty("--" + name, value);
      root.style.colorScheme = isDark ? "dark" : "light";
      const name = isDark ? "kovan-dark" : "kovan-light";
      monaco.editor.defineTheme(name, {
        base: isDark ? "vs-dark" : "vs",
        inherit: true,
        rules: [],
        colors: theme,
      });
      monaco.editor.setTheme(name);
      if (editor && fontSize) editor.updateOptions({ fontSize, lineHeight: Math.round(fontSize * 1.55) });
    },

    /** Creates the model of a file; the language comes from its name. */
    open(id, path, text) {
      if (documents.has(id)) return;
      const language = languageFor(path);
      // The id keeps two tabs of the same file apart; the path keeps the extension for the language services.
      const uri = monaco.Uri.from({ scheme: "file", path: "/" + id + path });
      const model = monaco.editor.createModel(text, language, uri);
      const entry = {
        model,
        savedVersion: model.getAlternativeVersionId(),
        dirty: false,
        viewState: null,
        language,
        replacing: false,
        path,
        mode: "editor",
      };
      documents.set(id, entry);
      model.onDidChangeContent(() => {
        if (!entry.replacing) updateDirty(id);
        schedulePreview(id);
      });
      post({ type: "opened", id, language: languageName(language) });
    },

    /** Shows a file's model in the editor, with the cursor and scroll position it had. */
    show(id) {
      const entry = documents.get(id);
      if (!entry || !editor) return;
      if (current && current !== id && documents.has(current)) {
        documents.get(current).viewState = editor.saveViewState();
      }
      current = id;
      editor.setModel(entry.model);
      editor.updateOptions({ wordWrap: wordWrapFor(entry.language) });
      if (entry.viewState) editor.restoreViewState(entry.viewState);
      preview.forget();
      applyMode();
      if (entry.mode !== "preview") editor.focus();
      postCursor();
    },

    /** Gives the keyboard to the editor, or to the preview when only it shows. */
    focus() {
      const entry = current && documents.get(current);
      if (entry && entry.mode === "preview") {
        window.document.getElementById("preview").focus();
      } else if (editor) {
        editor.focus();
      }
    },

    /**
     * Runs a find command on the file that shows: `show` opens the find box, `next` and `previous` move
     * to a match, `useSelection` searches for the selection. The editor takes the keyboard.
     */
    find(action) {
      const command = findActions[action];
      if (!editor || !current || !command) return;
      editor.focus();
      editor.trigger("kovan", command, null);
    },

    /** Sets a Markdown file's mode: `editor`, `split` or `preview`. */
    setPreview(id, mode) {
      const entry = documents.get(id);
      if (!entry || !["editor", "split", "preview"].includes(mode)) return;
      entry.mode = mode;
      if (id === current) {
        applyMode();
        if (mode === "preview") window.document.getElementById("preview").focus();
        else if (editor) editor.focus();
      }
    },

    /** Disposes a file's model. */
    close(id) {
      const entry = documents.get(id);
      if (!entry) return;
      if (current === id) {
        current = null;
        if (editor) editor.setModel(null);
        preview.forget();
        applyMode();
      }
      entry.model.dispose();
      documents.delete(id);
    },

    /** Replaces the text with the file's contents on disk; undo can still go back. */
    replace(id, text) {
      const entry = documents.get(id);
      if (!entry) return;
      const model = entry.model;
      // The edit itself is not a change of the user's: no "dirty" in between.
      entry.replacing = true;
      try {
        model.pushEditOperations([], [{ range: model.getFullModelRange(), text }], () => null);
        model.pushStackElement();
      } finally {
        entry.replacing = false;
      }
      entry.savedVersion = model.getAlternativeVersionId();
      updateDirty(id);
    },

    /** The current text of a file's model (unsaved changes included), or null. */
    text(id) {
      const entry = documents.get(id);
      return entry ? entry.model.getValue() : null;
    },

    /** Asks for a `save` message with the current text. */
    requestSave(id) {
      save(id);
    },

    /** Records that the text of the given version is on disk. */
    markSaved(id, version) {
      const entry = documents.get(id);
      if (!entry) return;
      entry.savedVersion = version;
      updateDirty(id);
    },
  };

  require.config({ paths: { vs: "monaco/vs" } });
  require(["vs/editor/editor.main"], function () {
    // A single file has no project: imports cannot resolve, so only syntax errors are reported.
    const diagnostics = { noSemanticValidation: true, noSyntaxValidation: false };
    if (monaco.typescript) {
      monaco.typescript.typescriptDefaults.setDiagnosticsOptions(diagnostics);
      monaco.typescript.javascriptDefaults.setDiagnosticsOptions(diagnostics);
    }
    if (monaco.json) {
      monaco.json.jsonDefaults.setDiagnosticsOptions({ validate: true, allowComments: true, enableSchemaRequest: false });
    }

    editor = monaco.editor.create(window.document.getElementById("editor"), {
      model: null,
      automaticLayout: true,
      fontFamily: "'JetBrains Mono', Menlo, monospace",
      fontSize: 13,
      lineHeight: 20,
      fontLigatures: false,
      minimap: { enabled: true },
      scrollBeyondLastLine: false,
      smoothScrolling: true,
      cursorBlinking: "smooth",
      renderWhitespace: "selection",
      bracketPairColorization: { enabled: true },
      guides: { bracketPairs: true, indentation: true },
      stickyScroll: { enabled: true },
      padding: { top: 8 },
      links: false,
      fixedOverflowWidgets: true,
      theme: "vs-dark",
    });
    editor.addCommand(monaco.KeyMod.CtrlCmd | monaco.KeyCode.KeyS, () => {
      if (current) save(current);
    });
    editor.onDidChangeCursorPosition(() => {
      if (!cursorTimer) cursorTimer = setTimeout(postCursor, 100);
    });
    editor.onDidScrollChange(syncPreview);
    post({ type: "ready" });
  });
})();
