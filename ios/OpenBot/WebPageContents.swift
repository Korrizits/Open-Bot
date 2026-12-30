import Foundation

struct WebPageContents {
    let text: String
    let tables: [WebTable]

    init(_ raw: [String: Any]) {
        let items = raw["tables"] as? [[String: Any]] ?? []
        let snapshots: [WebTable?] = items.prefix(WebTable.tableLimit).map { item in
            guard let rows = item["rows"] as? [[String]], let columns = item["columns"] as? [String] else {
                return nil
            }
            return WebTable(
                title: item["title"] as? String ?? "", columns: columns, rows: rows,
                shortened: item["shortened"] as? Bool ?? false)
        }
        tables = snapshots.compactMap { $0 }
        // Only native integer entries created in the isolated world refer
        // to tables. A page containing the text “0” stays literal text.
        var parts = [String]()
        var budget = 120_000
        for element in (raw["blocks"] as? [Any] ?? []).prefix(WebTable.tableLimit * 2 + 1) {
            guard budget > 0 else { break }
            let part: String
            if let segment = element as? String {
                part = String(segment.prefix(budget))
            } else if let index = element as? Int, snapshots.indices.contains(index),
                let table = snapshots[index]
            {
                part = table.text(limit: budget)
            } else {
                continue
            }
            if !part.isEmpty {
                budget -= part.count + 1
                parts.append(part)
            }
        }
        text = parts.joined(separator: "\n").trimmed
    }

    // Read in WebKit's isolated world. Never interpolate input,
    // credentials, a user's question or another page's contents here.
    static let preflight = #"""
        const articles = document.querySelectorAll("article");
        const container = document.querySelector('main, [role="main"]')
            || (articles.length === 1 ? articles[0] : document.body);
        if (!container) return null;
        const shown = el => {
            const rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0 && getComputedStyle(el).visibility === "visible" &&
                (!el.checkVisibility || el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}));
        };
        const protectedPage = Array.from(document.querySelectorAll(
            'input[type=password],input[autocomplete=one-time-code],input[autocomplete=cc-number],iframe[src*="captcha"]'
        )).some(shown);
        if (protectedPage) return { protected: true, url: document.location.href };
        """#

    static let script =
        preflight + "\n" + #"""
            // A search results list can be nested inside the GET form
            // that contains its query. Read published result rows only.
            // Never copy values, labels, editable text or arbitrary forms.
            const omitted = 'noscript,script,style,template,input,label,button,select,textarea,output,legend,' +
                '[contenteditable],[role=textbox],[role=combobox],[aria-hidden=true],[hidden],[inert]';
            const searchForms = new Set();
            for (const form of document.forms) {
                if (form.method !== "get" || form.querySelector('textarea,select,[contenteditable]')) continue;
                let destination;
                try { destination = new URL(form.action); } catch { continue; }
                if (destination.origin !== location.origin) continue;
                const controls = Array.from(form.querySelectorAll('input'));
                const fields = controls.filter(field => !['submit','hidden','button','reset','image'].includes(field.type));
                if (fields.length === 1 && ['text','search'].includes(fields[0].type) && shown(fields[0]) &&
                    /^(q|query|s|search|search_query|term|keyword|keywords)$/.test(fields[0].name)) {
                    searchForms.add(form);
                }
            }
            const readable = el => {
                if (!el || el.closest(omitted) || !shown(el)) return false;
                const form = el.closest('form');
                if (!form) return true;
                if (!searchForms.has(form)) return false;
                const item = el.closest('li,article,dt,dd,h1,h2,h3,[role=listitem],.result,.search-result');
                return !!item && form.contains(item);
            };
            // Keep table values aligned with their visible headers. A missing
            // or private cell stays blank instead of shifting later columns.
            const tables = [], visited = new Map();
            let tableBudget = 72000;
            const bounded = (root, max) => {
                const fragments = [];
                if (!root || !readable(root)) return "";
                const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
                let length = 0, scanned = 0;
                while (length < max && walk.nextNode() && ++scanned <= 300) {
                    const node = walk.currentNode;
                    const value = node.nodeValue.slice(0, max).trim();
                    if (!value || !readable(node.parentElement)) continue;
                    fragments.push(value);
                    length += value.length + 1;
                }
                return fragments.join(" ").slice(0, max);
            };
            const tableSnapshot = table => {
                if (tables.length >= maxTables || tableBudget < 1 || !readable(table) ||
                    table.closest("form,[role=presentation],[role=none]") ||
                    table.querySelector("table") || table.rows.length < 2) return null;
                const columns = [], rows = [];
                let shortened = false, carry = [], section = null;
                const caption = bounded(table.caption, 121);
                for (let n = 0; n < table.rows.length; n++) {
                    if (rows.length >= maxRows || n >= maxRows * 3 || tableBudget <= 0) {
                        shortened = true;
                        break;
                    }
                    const tr = table.rows[n];
                    if (section !== tr.parentElement) { carry = []; section = tr.parentElement; }
                    const heading = section.tagName === "THEAD" || (!table.tHead && n === 0 &&
                        tr.cells.length > 0 && tr.cells.length <= maxColumns &&
                        Array.from(tr.cells).every(c => c.tagName === "TH" && c.scope !== "row"));
                    const line = Array(maxColumns).fill("");
                    const occupied = new Set();
                    for (let i = 0; i < carry.length; i++) {
                        if (carry[i]?.left > 0) {
                            line[i] = carry[i].value;
                            carry[i].left--;
                            occupied.add(i);
                        }
                    }
                    if (!readable(tr)) continue;
                    let pos = 0;
                    for (const cell of tr.cells) {
                        while (occupied.has(pos)) pos++;
                        if (pos >= maxColumns || tableBudget <= 0) { shortened = true; break; }
                        const value = bounded(cell, maxCell + 1);
                        if (value.length > maxCell || pos + cell.colSpan > maxColumns) shortened = true;
                        const span = Math.min(cell.colSpan, maxColumns - pos);
                        for (let s = 0; s < span; s++) {
                            const i = pos + s;
                            const contents = s === 0 || heading ? value : "";
                            line[i] = contents;
                            if (cell.rowSpan !== 1) {
                                carry[i] = {left: (cell.rowSpan || maxRows + 1) - 1, value: contents};
                            }
                        }
                        pos += span;
                    }
                    while (line.length && !line[line.length - 1]) line.pop();
                    if (!line.length) continue;
                    tableBudget -= line.join(" ").length;
                    if (heading) {
                        line.forEach((name, i) => {
                            const previous = columns[i] || "";
                            columns[i] = previous && name && previous !== name ?
                                (previous + " / " + name).slice(0, 144) : name || previous;
                        });
                    } else {
                        rows.push(line);
                    }
                }
                if (!rows.length || (columns.length < 2 && rows.every(row => row.length < 2))) return null;
                return {title: caption, columns, rows, shortened};
            };
            const links = [];
            if (collectLinks) {
                for (const anchor of container.querySelectorAll('a[href]')) {
                    if (links.length >= 100) break;
                    if (anchor.hasAttribute('download') || !readable(anchor) || anchor.querySelector(omitted)) continue;
                    const name = bounded(anchor, 130) || (anchor.getAttribute('aria-label') || "").trim();
                    if (name && anchor.href.length <= 2048) links.push({title: name.slice(0,130), href: anchor.href});
                }
            }
            // A manual selection may span protected controls or an editor.
            // Intersect it with individually readable text nodes instead of
            // returning the unfiltered selection string.
            const selected = collectLinks ? null : window.getSelection();
            const range = selected && !selected.isCollapsed && selected.rangeCount ?
                selected.getRangeAt(0) : null;
            const blocks = [];
            let fragments = [], length = 0, visitedNodes = 0;
            const flush = () => {
                if (fragments.length) blocks.push(fragments.join("\n"));
                fragments = [];
            };
            const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT);
            while (walker.nextNode() && length < 120000 && ++visitedNodes <= 60000) {
                const node = walker.currentNode, parent = node.parentElement;
                if (range && !range.intersectsNode(node)) continue;
                const start = range?.startContainer === node ? range.startOffset : 0;
                const end = range?.endContainer === node ? range.endOffset : node.length;
                const text = node.nodeValue.slice(start, Math.min(end, start + 120000 - length)).trim();
                if (!text || !readable(parent)) continue;
                const table = !range && parent.closest("table");
                if (table) {
                    if (!visited.has(table)) {
                        const snapshot = tableSnapshot(table);
                        visited.set(table, !!snapshot);
                        if (snapshot) {
                            flush();
                            blocks.push(tables.length);
                            tables.push(snapshot);
                        }
                    }
                    if (visited.get(table)) continue;
                }
                fragments.push(text);
                length += text.length + 1;
            }
            flush();
            // No URL is fetched here. Only draw an existing, visible, decoded
            // article image. Canvas origin rules still apply. Ignore cross-origin
            // images without CORS, controls, hidden pixels and small identity icons.
            const artwork = () => {
                if (!collectImage || range || !container.matches('main, article, [role="main"]')) return null;
                const pictures = container.querySelectorAll('img');
                for (let i=0; i<Math.min(32, pictures.length); i++) {
                    const image = pictures[i];
                    if (!image.complete || image.naturalWidth < 240 || image.naturalHeight < 128 ||
                        !readable(image) || image.closest('form,header,footer,nav,aside,dialog,[role=dialog],[role=button]')) continue;
                    const rect = image.getBoundingClientRect();
                    if (rect.width < 160 || rect.height < 85 || rect.width / rect.height > 3 ||
                        rect.width / rect.height < 0.8 || rect.top < 0 || rect.bottom > innerHeight ||
                        rect.left < 0 || rect.right > innerWidth) continue;
                    let clear = true;
                    for (let node = image; node && node !== document; node = node.parentElement) {
                        const css = getComputedStyle(node);
                        if (css.filter !== 'none' || css.opacity !== '1' || css.clipPath !== 'none' ||
                            (css.maskImage && css.maskImage !== 'none')) { clear = false; break; }
                    }
                    if (!clear) continue;
                    for (const x of [0.15, 0.5, 0.85]) {
                        for (const y of [0.15, 0.5, 0.85]) {
                            if (document.elementFromPoint(rect.left+rect.width*x, rect.top+rect.height*y) !== image) clear = false;
                        }
                    }
                    if (!clear) continue;
                    try {
                        const canvas = document.createElement('canvas');
                        canvas.width = imageWidth; canvas.height = imageHeight;
                        const context = canvas.getContext('2d', {alpha:false});
                        const scale = Math.max(imageWidth/image.naturalWidth, imageHeight/image.naturalHeight);
                        const w = imageWidth/scale, h = imageHeight/scale;
                        context.drawImage(image, (image.naturalWidth-w)/2, (image.naturalHeight-h)/2,
                            w,h,0,0,imageWidth,imageHeight);
                        const pixels = canvas.toDataURL('image/jpeg', 0.68);
                        if (pixels.length < 44000) return pixels;
                    } catch { /* Returning text and links is still useful. */ }
                }
                return null;
            };
            return { blocks, tables, title: document.title.substring(0, 500), links,
                     url: document.location.href, preview: artwork() };
            """#
}
