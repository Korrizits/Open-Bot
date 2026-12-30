import Foundation

/// Isolated-world handles refer to the exact, still-empty DOM nodes. Labels
/// must match a short list of writing tasks. Existing values, even those of
/// ordinary fields, never cross the JavaScript boundary. No submit, click,
/// keyboard event, selection of an account, or automatic retry.
enum WebDraftScript {
    static let source =
        WebPageContents.preflight + "\n" + #"""
            const fail = () => ({ error: "changed" });
            if (window !== window.top || location.href !== new URL(expected).href ||
                location.protocol !== "https:" || !document.body) return fail();
            const slot = Symbol.for("OpenBot.localDrafts");
            const sensitive = document.querySelector([
              'input[type=password]', '[autocomplete^="cc-" i]', '[autocomplete*="password" i]',
              '[autocomplete*="one-time-code" i]', '[name*="captcha" i]', 'iframe[src*="challenge" i]',
              'iframe[src*="captcha" i]', 'input[autocomplete="webauthn" i]'
            ].join(","));
            if (sensitive) { delete globalThis[slot]; return {protected:true}; }
            const candidates = Array.from(container.querySelectorAll('textarea, input[type="text" i], input:not([type])')).slice(0,80);
            const describe = el => {
                if (!el || !el.isConnected || el.ownerDocument !== document || !shown(el) ||
                    el.matches(":disabled, [readonly], [aria-disabled=true], [aria-readonly=true]") ||
                    el.closest("[hidden],[inert],[aria-hidden=true],dialog,[role=dialog],[contenteditable],template") ||
                    el.value !== "" || el.defaultValue !== "" || el.hasAttribute("list")) return null;
                const a = (el.getAttribute("autocomplete") || "").trim().toLowerCase();
                if (a && a !== "off") return null;
                const input = el instanceof HTMLInputElement;
                if (input ? el.type !== "text" : !(el instanceof HTMLTextAreaElement)) return null;
                const style = getComputedStyle(el), rect = el.getBoundingClientRect();
                if (style.pointerEvents === "none" || style.webkitTextSecurity === "disc" ||
                    rect.width < 50 || rect.height < 18 || rect.right <= 0 || rect.left >= document.documentElement.clientWidth) return null;
                const name = [el.name,el.id,el.placeholder,el.inputMode,el.form?.id,el.form?.name].join(" ");
                if (/auth|login|password|secret|token|key|captcha|code|otp|pin|bank|card|billing|credit|pay|email|phone|address|security|account|verification|checkout|private|recipient|user.?name/i.test(name)) return null;
                const form = el.form;
                let action = "";
                if (form) {
                    try {
                        const url = new URL(form.action || location.href);
                        if (url.origin !== location.origin || url.username || url.password ||
                            (form.target && form.target !== "_self") ||
                            /login|sign.?in|reset|auth|token|password|account|billing|checkout|pay|verify/i.test(url.pathname)) return null;
                        action = url.href;
                    } catch { return null; }
                }
                const labels = Array.from(el.labels || []).filter(l => shown(l) && l.control === el);
                if (labels.length !== 1 || labels[0].querySelector("input,textarea,select,[contenteditable]")) return null;
                const label = labels[0].innerText.replace(/\s+/gu," ").trim();
                const match = /^(?:your )?(comment|description|feedback|message|note|question|subject|summary|title)s?(?:\s*[:*])?$/i.exec(label);
                if (!match) return null;
                const limit = Math.min(input ? 240 : 2000, el.maxLength < 0 ? 2000 : el.maxLength);
                if (limit < 1) return null;
                return {node:el, form, action, label, purpose:match[1].toLowerCase(),
                        labelNode:labels[0], limit, multiline:!input, name};
            };
            const all = candidates.map(describe).filter(Boolean);
            const choices = all.filter(x => all.filter(y => x.purpose === y.purpose).length === 1).slice(0,8);
            if (!key) {
                const handles = new Map();
                const fields = choices.map((choice,index) => {
                    const {label,purpose,limit,multiline} = choice;
                    handles.set(nonce + "." + index, choice);
                    return {index,label,purpose,limit,multiline};
                });
                Object.defineProperty(globalThis, slot, {value:handles,configurable:true});
                return {fields};
            }
            const prior = globalThis[slot]?.get(key);
            delete globalThis[slot];
            if (!prior || !text || text.length > prior.limit || (!prior.multiline && /[\r\n]/.test(text))) return fail();
            const now = choices.find(x => x.node === prior.node);
            if (!now || Object.keys(prior).some(k => prior[k] !== now[k]) ||
                location.href !== new URL(expected).href || prior.node.value !== "") return fail();
            const proto = prior.multiline ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            Object.getOwnPropertyDescriptor(proto, "value").set.call(prior.node, text);
            prior.node.dispatchEvent(new Event("input", {bubbles:true}));
            if (prior.node.isConnected) prior.node.scrollIntoView({block:"center",behavior:"instant"});
            return {filled: prior.node.isConnected && prior.node.value === text};
            """#
}
