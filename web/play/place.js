// Keeps a keyboard's or a screen reader's place on a page that redraws itself.
// Every screen here is drawn by replacing <main>, which drops the focus onto
// <body>: after Register, the next Tab started again at the top of the page
// (2026-12-28). Until then <main> was also one live region, so each redraw
// read out the whole screen in place of the one line that changed.
//
//   * a new address: focus goes to the screen's title;
//   * a redraw of the same screen: back to the button pressed, or to the title
//     when that button is gone;
//   * an error, a notice or a line marked "says" is said, and nothing else is.
const LINES = ":is(.notice, .error, .says):not([role])";

export function keepPlace(view, said) {
  let last = null, tapped = null, moved = false, line = "", quiet;
  // The bar's title, or the page's own name on a page the bar has none for.
  const title = () => {
    const bar = document.getElementById("bar-title");
    return bar.classList.contains("sr-only") && view.querySelector("h2") || bar;
  };
  const focus = (el) => {
    if (!el.matches("a, button, input, select, textarea, summary")) el.tabIndex = -1;
    el.focus({ preventScroll: true });
  };
  // The same control in the new drawing: its id, or its data- attributes.
  const again = (el) => {
    const by = el.id ? `#${CSS.escape(el.id)}`
      : [...el.attributes].filter((a) => a.name.startsWith("data-")).map((a) => `[${a.name}="${CSS.escape(a.value)}"]`).join("");
    const found = by && view.querySelector(by);
    return found && !found.disabled && found.getClientRects().length ? found : null;
  };
  // Said after the focus has moved, or the move would talk over it; gone again
  // once said, so it is not also read twice in passing.
  const say = (words) => {
    clearTimeout(quiet); said.textContent = "";
    if (words) quiet = setTimeout(() => { said.textContent = words; quiet = setTimeout(() => { said.textContent = ""; }, 4000); }, 150);
  };
  // A tap is a new question: the same answer is said again. It is also the place
  // to come back to, whatever the focus does meanwhile: an iPhone leaves it in the
  // field she typed in, a closed "Are you sure?" puts it back there, and either
  // would bring the keyboard up again.
  view.addEventListener("click", (e) => {
    tapped = e.target.closest("a, button");
    if (tapped) { line = ""; say(""); }
  }, true);
  for (const what of ["pointerdown", "keydown"]) view.addEventListener(what, () => { tapped = null; }, true);
  document.addEventListener("focusin", (e) => { last = view.contains(e.target) ? e.target : null; });
  // Tapped away on purpose: no redraw may bring a phone's keyboard back up.
  document.addEventListener("focusout", (e) => queueMicrotask(() => {
    if (last === e.target && last.isConnected && !last.disabled && document.activeElement === document.body) last = null;
  }));
  window.addEventListener("hashchange", () => { moved = true; });
  new MutationObserver(() => {
    const now = [...view.querySelectorAll(LINES)].map((e) => e.textContent.trim()).filter(Boolean).join(" ");
    if (now !== line) say(line = now);
    if (view.querySelector(".placeholder, .spinner")) return;   // still loading
    const from = tapped || last;
    // Gone with the old drawing, or dropped while the button rested.
    const lost = from && document.activeElement === document.body && !(from.isConnected && from.disabled);
    if (moved) { moved = false; tapped = null; if (!view.contains(document.activeElement)) focus(title()); }
    else if (lost) { tapped = null; focus(from.isConnected ? from : again(from) || title()); }
  }).observe(view, { childList: true, subtree: true, characterData: true });
}
