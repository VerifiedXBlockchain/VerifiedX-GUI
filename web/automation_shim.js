// Automation builds only (?automation in the URL): keep the Flutter engine
// out of shadow DOM so page readers can traverse its semantics tree. The
// engine (3.7.12) falls back to a light-DOM host node when the glass pane
// element has no attachShadow property. Nothing changes without the
// query param.
(function () {
  if (!new URLSearchParams(location.search).has("automation")) {
    return;
  }
  var createElement = document.createElement.bind(document);
  document.createElement = function (tagName) {
    var element = createElement.apply(document, arguments);
    if (typeof tagName === "string" && tagName.toLowerCase() === "flt-glass-pane") {
      element.attachShadow = undefined;
    }
    return element;
  };
  console.log("[automation] light-DOM semantics enabled");
})();
