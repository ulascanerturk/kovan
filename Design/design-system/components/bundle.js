/* @ds-bundle: {"format": 4, "namespace": "Kovan", "components": [{"name": "Button"}, {"name": "IconButton"}, {"name": "Kbd"}, {"name": "Icon"}, {"name": "AccountBadge"}, {"name": "StatusDot"}, {"name": "StatusPill"}, {"name": "PurposeIcon"}, {"name": "FilterChip"}, {"name": "GroupHeader"}, {"name": "SessionRow"}, {"name": "Tab"}, {"name": "PickerButton"}, {"name": "SearchField"}, {"name": "PaletteItem"}, {"name": "SectionHeader"}, {"name": "TerminalLine"}, {"name": "ApprovalCard"}, {"name": "Composer"}, {"name": "Meter"}, {"name": "PurposePicker"}]} */
(function () {
  var React = window.React;
  var h = React.createElement;
  var ICONS = {"search": "<path d=\"M11 4a7 7 0 1 0 0 14a7 7 0 1 0 0-14z\"/><path d=\"M20 20l-4-4\"/>", "plus": "<path d=\"M12 5v14\"/><path d=\"M5 12h14\"/>", "close": "<path d=\"M6 6l12 12\"/><path d=\"M18 6L6 18\"/>", "chevron-right": "<path d=\"M9 6l6 6-6 6\"/>", "chevron-down": "<path d=\"M6 9l6 6 6-6\"/>", "folder": "<path d=\"M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z\"/>", "folder-plus": "<path d=\"M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z\"/><path d=\"M12 10v6\"/><path d=\"M9 13h6\"/>", "split-vertical": "<path d=\"M4 5h16v14H4z\"/><path d=\"M12 5v14\"/>", "split-horizontal": "<path d=\"M4 5h16v14H4z\"/><path d=\"M4 12h16\"/>", "sidebar": "<path d=\"M4 5h16v14H4z\"/><path d=\"M9 5v14\"/>", "inspector": "<path d=\"M4 5h16v14H4z\"/><path d=\"M15 5v14\"/>", "more": "<circle cx=\"5\" cy=\"12\" r=\"1.6\" fill=\"currentColor\" stroke=\"none\"/><circle cx=\"12\" cy=\"12\" r=\"1.6\" fill=\"currentColor\" stroke=\"none\"/><circle cx=\"19\" cy=\"12\" r=\"1.6\" fill=\"currentColor\" stroke=\"none\"/>", "send": "<path d=\"M12 19V5\"/><path d=\"M6 11l6-6 6 6\"/>", "model": "<path d=\"M7 7h10v10H7z\"/><path d=\"M10 3v4\"/><path d=\"M14 3v4\"/><path d=\"M10 17v4\"/><path d=\"M14 17v4\"/><path d=\"M3 10h4\"/><path d=\"M3 14h4\"/><path d=\"M17 10h4\"/><path d=\"M17 14h4\"/>", "account": "<path d=\"M12 12a4 4 0 1 0 0-8a4 4 0 1 0 0 8z\"/><path d=\"M4.5 20a7.5 7.5 0 0 1 15 0\"/>", "key": "<circle cx=\"8\" cy=\"15\" r=\"4\"/><path d=\"M11 12l9-9\"/><path d=\"M17 6l3 3\"/>", "shield-alert": "<path d=\"M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6z\"/><path d=\"M12 8v5\"/><path d=\"M12 16h0\"/>", "bell": "<path d=\"M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15z\"/><path d=\"M10 20.5a2 2 0 0 0 4 0\"/>", "check": "<path d=\"M5 12.5l4.5 4.5L19 7\"/>", "copy": "<path d=\"M8 8h11v11H8z\"/><path d=\"M16 8V5H5v11h3\"/>", "filter": "<path d=\"M4 5h16l-6 7.5V19l-4 1.5v-8z\"/>", "settings": "<path d=\"M4 6h9\"/><path d=\"M17 6h3\"/><path d=\"M4 12h3\"/><path d=\"M11 12h9\"/><path d=\"M4 18h11\"/><path d=\"M19 18h1\"/><circle cx=\"15\" cy=\"6\" r=\"2\"/><circle cx=\"9\" cy=\"12\" r=\"2\"/><circle cx=\"17\" cy=\"18\" r=\"2\"/>", "git-branch": "<circle cx=\"6\" cy=\"6\" r=\"2\"/><circle cx=\"6\" cy=\"18\" r=\"2\"/><circle cx=\"18\" cy=\"8\" r=\"2\"/><path d=\"M6 8v8\"/><path d=\"M18 10v1a4 4 0 0 1-4 4H8\"/>", "clock": "<circle cx=\"12\" cy=\"12\" r=\"8\"/><path d=\"M12 8v4l3 2\"/>", "play": "<path d=\"M8 5.5l11 6.5-11 6.5z\"/>", "stop": "<path d=\"M7 7h10v10H7z\"/>", "restart": "<path d=\"M20 12a8 8 0 1 1-2.34-5.66\"/><path d=\"M20 4v5h-5\"/>", "external": "<path d=\"M14 4h6v6\"/><path d=\"M20 4l-9 9\"/><path d=\"M18 14v5H5V6h5\"/>", "hive": "<path d=\"M12 2.8l8 4.6v9.2l-8 4.6-8-4.6V7.4z\"/>"};
  var PURPOSES = {"code": {"label": "Kod", "icon": "<path d=\"M8 7l-5 5 5 5\"/><path d=\"M16 7l5 5-5 5\"/><path d=\"M14 4l-4 16\"/>"}, "review": {"label": "İnceleme", "icon": "<path d=\"M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z\"/><path d=\"M12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6z\"/>"}, "test": {"label": "Test", "icon": "<path d=\"M9 3h6\"/><path d=\"M10 3v6l-5.5 9.5A1.7 1.7 0 0 0 6 21h12a1.7 1.7 0 0 0 1.5-2.5L14 9V3\"/><path d=\"M7.5 15h9\"/>"}, "debug": {"label": "Debug", "icon": "<path d=\"M8 9h8a2 2 0 0 1 2 2v3a6 6 0 0 1-12 0v-3a2 2 0 0 1 2-2z\"/><path d=\"M9 9V7a3 3 0 0 1 6 0v2\"/><path d=\"M12 13v7\"/><path d=\"M3 13h3\"/><path d=\"M18 13h3\"/><path d=\"M4 7l3 2\"/><path d=\"M20 7l-3 2\"/><path d=\"M4 20l3-2\"/><path d=\"M20 20l-3-2\"/>"}, "docs": {"label": "Doküman", "icon": "<path d=\"M5 4.5A1.5 1.5 0 0 1 6.5 3H19v15H6.5A1.5 1.5 0 0 0 5 19.5z\"/><path d=\"M5 19.5A1.5 1.5 0 0 0 6.5 21H19\"/><path d=\"M9 7h6\"/><path d=\"M9 11h4\"/>"}, "deploy": {"label": "Deploy", "icon": "<path d=\"M12 15V4\"/><path d=\"M7 9l5-5 5 5\"/><path d=\"M4 15v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3\"/>"}, "refactor": {"label": "Refactor", "icon": "<path d=\"M4 7h13\"/><path d=\"M14 4l3 3-3 3\"/><path d=\"M20 17H7\"/><path d=\"M10 14l-3 3 3 3\"/>"}, "research": {"label": "Araştırma", "icon": "<path d=\"M11 4a7 7 0 1 0 0 14a7 7 0 1 0 0-14z\"/><path d=\"M20 20l-4-4\"/>"}, "shell": {"label": "Kabuk", "icon": "<path d=\"M5 7l5 5-5 5\"/><path d=\"M12 17h7\"/>"}};
  var STATUS = {
    running: { label: 'Çalışıyor', shape: 'circle' },
    waiting: { label: 'Onay bekliyor', shape: 'hex' },
    input: { label: 'Girdi bekliyor', shape: 'hex', tone: 'waiting' },
    done: { label: 'Tamamlandı', shape: 'ring' },
    failed: { label: 'Hata', shape: 'diamond' },
    idle: { label: 'Boşta', shape: 'dot' }
  };

  function cx() { return Array.prototype.filter.call(arguments, Boolean).join(' '); }
  function omit(obj, keys) {
    var out = {};
    for (var k in obj) { if (Object.prototype.hasOwnProperty.call(obj, k) && keys.indexOf(k) < 0) out[k] = obj[k]; }
    return out;
  }

  function Icon(p) {
    var size = p.size || 16;
    var inner = ICONS[p.name] || (PURPOSES[p.name] && PURPOSES[p.name].icon) || '';
    var labelled = !!p.label;
    return h('svg', {
      className: cx('kv-icon', p.className),
      width: size, height: size, viewBox: '0 0 24 24',
      fill: 'none', stroke: 'currentColor', strokeWidth: p.strokeWidth || 1.75,
      strokeLinecap: 'round', strokeLinejoin: 'round',
      role: labelled ? 'img' : undefined,
      'aria-label': labelled ? p.label : undefined,
      'aria-hidden': labelled ? undefined : 'true',
      style: p.color ? { color: p.color } : undefined,
      dangerouslySetInnerHTML: { __html: inner }
    });
  }

  function Kbd(p) {
    return h('kbd', { className: cx('kv-kbd', p.className) }, p.children);
  }

  function Button(p) {
    var variant = p.variant || 'secondary';
    var size = p.size || 'md';
    var rest = omit(p, ['variant', 'size', 'icon', 'kbd', 'children', 'className']);
    return h('button', Object.assign({ type: 'button' }, rest, {
      className: cx('kv-btn', 'kv-btn--' + variant, 'kv-btn--' + size, p.className)
    }),
      p.icon ? h(Icon, { name: p.icon, size: size === 'sm' ? 14 : 16 }) : null,
      p.children != null ? h('span', { className: 'kv-btn__label' }, p.children) : null,
      p.kbd ? h('span', { className: 'kv-btn__kbd' }, p.kbd) : null
    );
  }

  function IconButton(p) {
    var variant = p.variant || 'ghost';
    var size = p.size || 'md';
    var rest = omit(p, ['variant', 'size', 'icon', 'label', 'className']);
    return h('button', Object.assign({ type: 'button' }, rest, {
      'aria-label': p.label, title: p.label,
      className: cx('kv-iconbtn', 'kv-iconbtn--' + variant, 'kv-iconbtn--' + size, p.className)
    }), h(Icon, { name: p.icon, size: size === 'sm' ? 14 : 16 }));
  }

  function AccountBadge(p) {
    var size = p.size || 14;
    var color = p.color || 'teal';
    var decorative = !!p.decorative;
    return h('span', {
      className: cx('kv-badge', 'kv-badge--' + size, p.className),
      style: { background: 'var(--account-' + color + ')' },
      role: decorative ? undefined : 'img',
      'aria-label': decorative ? undefined : (p.name ? p.name + ' hesabı' : undefined),
      'aria-hidden': decorative ? 'true' : undefined,
      title: p.name ? p.name + ' hesabı' : undefined
    }, p.letter);
  }

  function StatusGlyph(status, size) {
    var s = STATUS[status] || STATUS.idle;
    var tone = s.tone || status;
    var color = 'var(--status-' + tone + ')';
    var shape;
    if (s.shape === 'circle') shape = h('circle', { cx: 8, cy: 8, r: 4.5, fill: color });
    else if (s.shape === 'hex') shape = h('path', { d: 'M8 2.4L12.85 5.2V10.8L8 13.6L3.15 10.8V5.2Z', fill: color, stroke: color, strokeWidth: 1.2, strokeLinejoin: 'round' });
    else if (s.shape === 'ring') shape = h('circle', { cx: 8, cy: 8, r: 4, fill: 'none', stroke: color, strokeWidth: 2 });
    else if (s.shape === 'diamond') shape = h('path', { d: 'M8 2.8L13.2 8L8 13.2L2.8 8Z', fill: color, stroke: color, strokeWidth: 1, strokeLinejoin: 'round' });
    else shape = h('circle', { cx: 8, cy: 8, r: 3, fill: color });
    return h('svg', { width: size, height: size, viewBox: '0 0 16 16', 'aria-hidden': 'true', className: status === 'running' ? 'kv-pulse' : undefined }, shape);
  }

  function StatusDot(p) {
    var s = STATUS[p.status] || STATUS.idle;
    return h('span', { className: cx('kv-statusdot', p.className), role: 'img', 'aria-label': p.label || s.label, title: p.label || s.label },
      StatusGlyph(p.status, p.size || 12));
  }

  function StatusPill(p) {
    var s = STATUS[p.status] || STATUS.idle;
    var tone = s.tone || p.status;
    return h('span', {
      className: cx('kv-pill', p.className),
      style: { background: 'var(--status-' + tone + '-soft)', color: 'var(--status-' + tone + ')' }
    }, StatusGlyph(p.status, 10), h('span', null, p.label || s.label));
  }

  function PurposeIcon(p) {
    var size = p.size || 'md';
    var px = { sm: [24, 14, 6], md: [30, 17, 7], lg: [38, 20, 9] }[size] || [30, 17, 7];
    var meta = PURPOSES[p.purpose] || PURPOSES.shell;
    return h('span', {
      className: cx('kv-ptile', p.selected && 'is-selected', p.className),
      style: { width: px[0], height: px[0], borderRadius: px[2], color: 'var(--purpose-' + (p.purpose || 'shell') + ')' },
      role: p.decorative ? undefined : 'img',
      'aria-label': p.decorative ? undefined : 'Amaç: ' + meta.label,
      'aria-hidden': p.decorative ? 'true' : undefined
    }, h('svg', {
      width: px[1], height: px[1], viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', strokeWidth: 1.8,
      strokeLinecap: 'round', strokeLinejoin: 'round', 'aria-hidden': 'true',
      dangerouslySetInnerHTML: { __html: meta.icon }
    }));
  }

  function FilterChip(p) {
    var rest = omit(p, ['label', 'account', 'pressed', 'className']);
    return h('button', Object.assign({ type: 'button' }, rest, {
      'aria-pressed': !!p.pressed,
      className: cx('kv-chip', p.pressed && 'is-on', p.account && 'has-badge', p.className)
    }),
      p.account ? h(AccountBadge, { letter: p.account.letter, color: p.account.color, size: 18, decorative: true, className: 'kv-chip__badge' }) : null,
      h('span', null, p.label));
  }

  function GroupHeader(p) {
    var open = p.open !== false;
    return h('button', {
      type: 'button', className: cx('kv-group', p.className), 'aria-expanded': open, onClick: p.onToggle
    },
      h('span', { className: 'kv-group__chev', style: { transform: open ? 'rotate(90deg)' : 'none' } }, h(Icon, { name: 'chevron-right', size: 12, strokeWidth: 2.4 })),
      h(Icon, { name: 'folder', size: 15, className: 'kv-group__folder' }),
      h('span', { className: 'kv-group__name' }, p.name),
      p.waiting ? h(StatusDot, { status: 'waiting', size: 11, label: 'Onay bekleyen ajan var' }) : null,
      p.running ? h(StatusDot, { status: 'running', size: 11, label: 'Çalışan ajan var' }) : null,
      p.count != null ? h('span', { className: 'kv-group__count' }, p.count) : null
    );
  }

  function SessionRow(p) {
    var a = p.account || null;
    var rest = omit(p, ['title', 'model', 'account', 'purpose', 'status', 'shortcut', 'active', 'className']);
    return h('button', Object.assign({ type: 'button' }, rest, {
      className: cx('kv-row', p.active && 'is-active', p.className),
      'aria-current': p.active ? 'true' : undefined
    }),
      h(PurposeIcon, { purpose: p.purpose, size: 'md', selected: p.active }),
      h('span', { className: 'kv-row__text' },
        h('span', { className: 'kv-row__title' }, p.title),
        h('span', { className: 'kv-row__meta' },
          a ? h(AccountBadge, { letter: a.letter, color: a.color, name: a.name, size: 14 }) : null,
          h('span', { className: 'kv-row__model' }, p.model))),
      h('span', { className: 'kv-row__side' },
        h(StatusDot, { status: p.status || 'idle', size: 12 }),
        p.shortcut ? h('span', { className: 'kv-row__key' }, p.shortcut) : null)
    );
  }

  function Tab(p) {
    var a = p.account || null;
    var rest = omit(p, ['title', 'purpose', 'account', 'active', 'className']);
    return h('button', Object.assign({ type: 'button', role: 'tab' }, rest, {
      'aria-selected': !!p.active, className: cx('kv-tab', p.active && 'is-active', p.className)
    }),
      h('span', { style: { color: 'var(--purpose-' + (p.purpose || 'shell') + ')', display: 'inline-flex' } }, h(Icon, { name: p.purpose || 'shell', size: 14, strokeWidth: 1.9 })),
      h('span', { className: 'kv-tab__title' }, p.title),
      a ? h(AccountBadge, { letter: a.letter, color: a.color, name: a.name, size: 14 }) : null);
  }

  function PickerButton(p) {
    var rest = omit(p, ['icon', 'account', 'label', 'detail', 'className']);
    return h('button', Object.assign({ type: 'button', 'aria-haspopup': 'listbox' }, rest, { className: cx('kv-picker', p.className) }),
      p.account ? h(AccountBadge, { letter: p.account.letter, color: p.account.color, size: 18, decorative: true }) :
        (p.icon ? h('span', { className: 'kv-picker__icon' }, h(Icon, { name: p.icon, size: 15 })) : null),
      h('span', { className: 'kv-picker__label' }, p.label),
      p.detail ? h('span', { className: 'kv-picker__detail' }, p.detail) : null,
      h('span', { className: 'kv-picker__chev' }, h(Icon, { name: 'chevron-down', size: 12, strokeWidth: 2.4 })));
  }

  function SearchField(p) {
    var id = p.id || 'kv-search';
    var rest = omit(p, ['scope', 'kbd', 'label', 'className', 'id', 'size']);
    return h('div', { className: cx('kv-search', p.size === 'lg' && 'kv-search--lg', p.className) },
      h('label', { htmlFor: id, className: 'kv-search__icon' }, h(Icon, { name: 'search', size: p.size === 'lg' ? 18 : 15, label: p.label || 'Ara' })),
      p.scope ? h('span', { className: 'kv-search__scope' }, p.scope) : null,
      h('input', Object.assign({ id: id, type: 'text', className: 'kv-search__input' }, rest)),
      p.kbd ? h(Kbd, null, p.kbd) : null);
  }

  function PaletteItem(p) {
    var rest = omit(p, ['title', 'subtitle', 'purpose', 'icon', 'account', 'meta', 'shortcut', 'selected', 'className']);
    var lead;
    if (p.account && !p.meta) lead = h(AccountBadge, { letter: p.account.letter, color: p.account.color, size: 28, decorative: true });
    else if (p.purpose) lead = h(PurposeIcon, { purpose: p.purpose, size: 'md', decorative: true });
    else lead = h('span', { className: 'kv-ptile', style: { width: 30, height: 30, borderRadius: 7, color: 'var(--ink-secondary)' } }, h(Icon, { name: p.icon || 'model', size: 16 }));
    return h('button', Object.assign({ type: 'button', role: 'option', 'aria-selected': !!p.selected }, rest, {
      className: cx('kv-pitem', p.selected && 'is-selected', p.className)
    }),
      lead,
      h('span', { className: 'kv-pitem__text' },
        h('span', { className: 'kv-pitem__title' }, p.title),
        p.subtitle ? h('span', { className: 'kv-pitem__sub' }, p.subtitle) : null),
      p.meta ? h('span', { className: 'kv-pitem__meta' },
        p.account ? h(AccountBadge, { letter: p.account.letter, color: p.account.color, name: p.account.name, size: 16 }) : null,
        h('span', null, p.meta)) : null,
      p.shortcut ? h(Kbd, null, p.shortcut) : null);
  }

  function SectionHeader(p) {
    var Tag = p.as || 'h2';
    return h('div', { className: cx('kv-section', p.className) },
      h(Tag, { className: 'kv-section__title' }, p.title),
      p.meta != null ? h('span', { className: 'kv-section__meta' }, p.meta) : null);
  }

  var LINE = {
    prompt: { g: '❯', gc: 'var(--honey-ink)', c: 'var(--ink-strong)' },
    agent: { g: '●', gc: 'var(--ink-secondary)', c: 'var(--ink)' },
    tool: { g: '⎿', gc: 'var(--term-gutter)', c: 'var(--ink-secondary)' },
    add: { g: '+', gc: 'var(--status-running)', c: 'var(--diff-add-ink)', bg: 'var(--diff-add-bg)' },
    del: { g: '−', gc: 'var(--status-failed)', c: 'var(--diff-del-ink)', bg: 'var(--diff-del-bg)' },
    cmd: { g: '$', gc: 'var(--status-running)', c: 'var(--ink-strong)' },
    out: { g: '', gc: 'var(--term-gutter)', c: 'var(--ink-secondary)' }
  };
  function TerminalLine(p) {
    var k = LINE[p.kind] || LINE.out;
    var gc = (p.kind === 'agent' && p.accent) ? 'var(--account-' + p.accent + ')' : k.gc;
    return h('div', { className: cx('kv-tline', 'kv-tline--' + (p.kind || 'out'), p.className), style: { color: k.c, background: k.bg } },
      h('span', { className: 'kv-tline__g', 'aria-hidden': 'true', style: { color: gc } }, k.g),
      h('span', { className: 'kv-tline__body' },
        p.tag ? h('span', { className: 'kv-tline__tag' }, p.tag) : null,
        h('span', { className: 'kv-tline__text' }, p.children)));
  }

  function ApprovalCard(p) {
    return h('section', { className: cx('kv-approval', p.className), 'aria-label': 'Onay gerekiyor' },
      h('div', { className: 'kv-approval__head' }, h(Icon, { name: 'shield-alert', size: 16 }), h('span', null, 'Onay gerekiyor · ' + (p.tool || 'Bash'))),
      h('code', { className: 'kv-approval__cmd' }, p.command),
      p.description ? h('p', { className: 'kv-approval__desc' }, p.description) : null,
      h('div', { className: 'kv-approval__actions' },
        h(Button, { variant: 'primary', size: 'sm', kbd: '⏎', onClick: p.onAllow }, p.allowLabel || 'Evet, çalıştır'),
        h(Button, { variant: 'secondary', size: 'sm', onClick: p.onAllowSession }, p.sessionLabel || 'Bu oturumda hep izin ver'),
        h(Button, { variant: 'secondary', size: 'sm', kbd: 'esc', onClick: p.onDeny }, p.denyLabel || 'Hayır, başka yol dene')));
  }

  function Composer(p) {
    var id = p.id || 'kv-composer';
    var rest = omit(p, ['model', 'account', 'onSend', 'className', 'id', 'hints']);
    return h('div', { className: cx('kv-composer', p.className) },
      h('div', { className: 'kv-composer__field' },
        h('label', { htmlFor: id, className: 'kv-composer__prompt' }, '❯'),
        h('input', Object.assign({ id: id, type: 'text', 'aria-label': 'Komut veya ajana mesaj', className: 'kv-composer__input' }, rest)),
        p.model ? h('span', { className: 'kv-composer__chip' },
          p.account ? h(AccountBadge, { letter: p.account.letter, color: p.account.color, size: 14, decorative: true }) : null,
          h('span', null, p.model)) : null,
        h(IconButton, { icon: 'send', label: 'Gönder', variant: 'primary', onClick: p.onSend })),
      p.hints ? h('div', { className: 'kv-composer__hints' }, p.hints.map(function (t, i) { return h('span', { key: i }, t); })) : null);
  }

  function Meter(p) {
    var v = Math.max(0, Math.min(100, p.value || 0));
    var warnAt = p.warnAt == null ? 70 : p.warnAt;
    var color = v >= warnAt ? 'var(--honey)' : (p.color ? 'var(--account-' + p.color + ')' : 'var(--status-running)');
    return h('div', { className: cx('kv-meter', p.className) },
      (p.label || p.valueLabel) ? h('div', { className: 'kv-meter__row' },
        p.label ? h('span', { className: 'kv-meter__label' }, p.label) : h('span'),
        p.valueLabel ? h('span', { className: 'kv-meter__value' }, p.valueLabel) : null) : null,
      h('div', { className: 'kv-meter__track', role: 'meter', 'aria-valuemin': 0, 'aria-valuemax': 100, 'aria-valuenow': v, 'aria-label': p.label || 'Kullanım' },
        h('div', { className: 'kv-meter__fill', style: { width: v + '%', background: color } })),
      p.note ? h('p', { className: 'kv-meter__note' }, p.note) : null);
  }

  function PurposePicker(p) {
    var keys = Object.keys(PURPOSES);
    return h('div', { className: cx('kv-ppicker', p.className), role: 'group', 'aria-label': 'Amaç ve sekme ikonu' },
      keys.map(function (k) {
        var on = p.value === k;
        return h('button', {
          key: k, type: 'button', 'aria-pressed': on, className: cx('kv-ppicker__item', on && 'is-on'),
          onClick: function () { if (p.onChange) p.onChange(k); }
        },
          h('span', { style: { color: 'var(--purpose-' + k + ')', display: 'inline-flex' } }, h(Icon, { name: k, size: 18, strokeWidth: 1.8 })),
          h('span', null, PURPOSES[k].label));
      }));
  }

  var api = {
    Button: Button, IconButton: IconButton, Kbd: Kbd, Icon: Icon,
    AccountBadge: AccountBadge, StatusDot: StatusDot, StatusPill: StatusPill, PurposeIcon: PurposeIcon,
    FilterChip: FilterChip, GroupHeader: GroupHeader, SessionRow: SessionRow, Tab: Tab,
    PickerButton: PickerButton, SearchField: SearchField, PaletteItem: PaletteItem, SectionHeader: SectionHeader,
    TerminalLine: TerminalLine, ApprovalCard: ApprovalCard, Composer: Composer,
    Meter: Meter, PurposePicker: PurposePicker,
    icons: Object.keys(ICONS), purposes: PURPOSES, statuses: STATUS
  };
  window.Kovan = Object.assign(window.Kovan || {}, api);
})();
