// Keeps a keyboard's or a screen reader's place on a page that redraws itself.
// Every screen here is drawn by replacing <main>, which drops the focus onto
// <body>: after Register, the next Tab started again at the top of the page
// (2026-12-28). Until then <main> was also one live region, so each redraw
// read out the whole screen in place of the one line that changed.
//
//   * a new address: focus goes to the screen's title;
//   * a redraw of the same screen: back to the button pressed, or to the title
//     when that button is gone;
//   * an error or a notice is said once, and nothing else is.
const LINES = ".notice:not([role]), .error:not([role])";

export function keepPlace(view, said) {
  let last = null, moved = false, line = "", quiet;
  const title = () => document.getElementById("bar-title");
  const focus = (el) => {
    if (!el.matches("a, button, input, select, textarea, summary")) el.tabIndex = -1;
    el.focus({ preventScroll: true });
  };
  // The same control in the new drawing: its id, or its data- attributes.
  const again = (el) => {
    const by = el.id ? `#${CSS.escape(el.id)}`
      : [...el.attributes].filter((a) => a.name.startsWith("data-")).map((a) => `[${a.name}="${CSS.escape(a.value)}"]`).join("");
    const found = by && view.querySelector(by);
    return found && !found.disabled ? found : null;
  };
  // A tap is a new question: the same answer is said again. It is also the place
  // to come back to: an iPhone leaves the focus in the field she typed in, and
  // that would bring the keyboard up again.
  view.addEventListener("click", (e) => {
    line = said.textContent = "";
    last = e.target.closest("a, button") || last;
  }, true);
  document.addEventListener("focusin", (e) => { last = view.contains(e.target) ? e.target : null; });
  // Tapped away on purpose: no redraw may bring a phone's keyboard back up.
  document.addEventListener("focusout", (e) => queueMicrotask(() => {
    if (last === e.target && last.isConnected && !last.disabled && document.activeElement === document.body) last = null;
  }));
  window.addEventListener("hashchange", () => { moved = true; });
  new MutationObserver(() => {
    const now = [...view.querySelectorAll(LINES)].map((e) => e.textContent.trim()).filter(Boolean).join(" ");
    if (now !== line) {
      said.textContent = line = now;
      clearTimeout(quiet); quiet = setTimeout(() => { said.textContent = ""; }, 4000);   // said, so not also read twice in passing
    }
    if (view.querySelector(".placeholder, .spinner")) return;   // still loading
    // Gone with the old drawing, or dropped while the button rested.
    const lost = last && document.activeElement === document.body && !(last.isConnected && last.disabled);
    if (moved) { moved = false; if (!view.contains(document.activeElement)) focus(title()); }
    else if (lost) focus(last.isConnected ? last : again(last) || title());
  }).observe(view, { childList: true, subtree: true, characterData: true });
}
