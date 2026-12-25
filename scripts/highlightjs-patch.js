
// Appended by vendor-highlightjs.sh. The stock XML grammar reads everything after a script or
// style tag as code, also after a self-closing one in JSX and when the content is markup,
// as in an Android `<style>` or an HTML template.
for (const mode of hljs.getLanguage("xml").contains) {
  if (!/^<(script|style)/.test(mode.begin?.source)) continue;
  const embedded = mode.starts;
  let input, start, end, isMarkup;
  mode["on:begin"] = (match) => {
    // Reusing the answer inside a scanned range keeps the total work linear.
    if (match.input !== input || match.index < start || match.index >= end) {
      const token = /"[^"]*"|'[^'\n]*'|`[^`]*`|[{}]|\/?>/g;
      ({ input, index: start } = match);
      token.lastIndex = start;
      let depth = 0, found;
      while ((found = token.exec(input)?.[0])) {
        if (found === "{") depth++;
        else if (found === "}") depth--;
        else if (depth <= 0 && found.endsWith(">")) break;
      }
      end = found ? token.lastIndex : input.length;
      const next = /\s*</y;
      next.lastIndex = end;
      isMarkup = found === "/>" || next.test(input);
    }
    // Not `ignoreMatch()`: after it, Highlight.js can skip the rule for ordinary tags.
    match.rule.starts = isMarkup ? undefined : embedded;
  };
}

// Only a block opens parameters; any other `|` would color the code up to the next one.
// The lookbehind follows the `|`: before it, it would run at every space and be slow.
hljs.getLanguage("ruby").contains.find((mode) => mode.className === "params").begin =
  /\|(?<=(?:\{|\bdo)\s*\|)(?!=)/;
