import Foundation

/// One atomic observation and motion in WebKit's isolated world. No call to
/// click(), submit(), focus() or any page-supplied script. Every label comes
/// from visible non-interactive content. A site can still react to scrolling
/// or opening a disclosure, so a navigation invalidates the entire result.
enum WebPageMoves {
    static let script =
        WebPageContents.preflight + "\n" + #"""
            const current = document.location.href;
            const fail = error => ({error, url: current});
            if (current !== new URL(expected).href) return fail("changed");
            const excluded = "script,style,noscript,form,input,textarea,select,button,label,output," +
              "template,dialog,[role=dialog],[role=textbox],[role=combobox],[role=button],[role=searchbox]," +
              "[contenteditable],[inert],[hidden],[aria-hidden=true]";
            const safe = node => node && !node.closest(excluded) && shown(node);
            const clean = text => text.replace(/\s+/gu, " ").trim();
            const label = element => {
                if (!safe(element)) return "";
                const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
                let count = 0, value = "";
                while (walker.nextNode() && ++count <= 40) {
                    const node = walker.currentNode;
                    if (!safe(node.parentElement)) continue;
                    value += " " + node.nodeValue.slice(0, 480);
                    if (value.length > 960) return "";
                }
                value = clean(value);
                if (value.length > 120 || /[\u202a-\u202e\u2066-\u2069]/u.test(value)) return "";
                return value;
            };
            const normalized = s => clean(s).normalize("NFKC").toLowerCase().replace(/[’‘]/gu,"'");
            const entries = (root, query) => {
                const values = root.querySelectorAll(query), output = [];
                for (let i=0; i<Math.min(200, values.length); i++) {
                    const name = label(values[i]);
                    if (name) output.push({name, node:values[i]});
                }
                return output;
            };
            const headings = 'h1,h2,h3,h4,h5,h6,[role=heading]';
            const summaries = 'details > summary:first-of-type';
            if (action === "list") {
                return {
                    url: current,
                    headings: entries(container,headings).slice(0,36).map(x => x.name),
                    sections: entries(container,summaries).slice(0,24).map(x => x.name)
                };
            }
            const scroll = y => window.scrollTo({top:y,behavior:"instant"});
            const centered = node => node.scrollIntoView({behavior:"instant",block:"center",inline:"nearest"});
            const visibleText = target => {
                const value = clean(target.nodeValue.slice(0,4096));
                if (value.length < 2 || !safe(target.parentElement)) return "";
                return value;
            };
            let focusText = "", toShow = null;
            if (action === "top" || action === "bottom" || action === "up" || action === "down") {
                const stride = Math.round(window.innerHeight * 0.82);
                const end = document.scrollingElement?.scrollHeight || document.documentElement.scrollHeight;
                scroll(action === "top" ? 0 : action === "bottom" ? end :
                       window.scrollY + (action === "up" ? -stride : stride));
                const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT);
                let count = 0;
                while (++count <= 8000 && walker.nextNode()) {
                    const item = walker.currentNode;
                    if (!item.nodeValue.trim()) continue;
                    const box = item.parentElement.getBoundingClientRect();
                    if (box.top < 0 || box.top > window.innerHeight || box.left > innerWidth || box.right < 0) continue;
                    const text = visibleText(item);
                    if (text) { focusText = text.slice(0,120); break; }
                }
            } else if (action === "section" || action === "expand") {
                const items = entries(container,action === "expand" ? summaries : headings);
                const matches = items.filter(item => normalized(item.name) === normalized(phrase));
                if (!matches.length) return fail("missing");
                if (matches.length > 1) return fail("ambiguous");
                const {name,node} = matches[0];
                if (action === "expand") {
                    const details = node.parentElement;
                    if (!(details instanceof HTMLDetailsElement) || !safe(details)) return fail("missing");
                    details.open = true;
                }
                toShow = node;
                focusText = name;
            } else if (action === "find" && phrase) {
                // Keep a bounded suffix across inline formatting. Never stitch
                // together separate paragraphs or skip over a protected control.
                const walker = document.createTreeWalker(container,NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
                const needle = normalized(phrase);
                let count = 0, tail = "", block = null;
                while (walker.nextNode() && ++count <= 16000) {
                    const item = walker.currentNode;
                    if (item.nodeType === Node.ELEMENT_NODE) {
                        if (item.matches("br,wbr,img,iframe," + excluded) || !safe(item) ||
                            getComputedStyle(item).display !== "inline") tail = "";
                        continue;
                    }
                    const parent = item.parentElement;
                    if (!safe(parent)) { tail = ""; continue; }
                    let root = parent;
                    while (root !== container && getComputedStyle(root).display === "inline") {
                        root = root.parentElement;
                    }
                    if (block !== root) tail = "";
                    block = root;
                    const text = tail + item.nodeValue.slice(0,4096);
                    if (normalized(text).includes(needle)) {
                        toShow = parent;
                        focusText = phrase;
                        break;
                    }
                    tail = item.nodeValue.length > 4096 ? "" : text.replace(/\s+/gu," ").slice(-480);
                }
                if (!toShow) return fail("missing");
            } else {
                return fail("unsupported");
            }
            if (toShow) centered(toShow);
            return {url:document.location.href, focus:focusText};
            """#
}
