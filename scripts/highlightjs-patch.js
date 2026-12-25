
// Appended by vendor-highlightjs.sh. Ruby and XML keep their 11.11.1 grammars, and only the rules
// that are slow on hostile input change. A grammar without the expected rule stops the bundle.
{
  const rule = (language, begin) => {
    const found = hljs.getLanguage(language).contains.filter((mode) => String(mode.begin) === begin);
    if (found.length !== 1) throw new Error(`highlightjs-patch: ${language} has no rule ${begin}`);
    return found[0];
  };

  // The form 11.13.0 uses: `\s*` crosses lines, so each blank line would read all the next ones.
  rule("ruby", String.raw`/^\s*=>/`).begin = /^[^\S\r\n\u2028\u2029]*=>/;

  // The content of a script or style tag is highlighted in every listed language and the best one
  // wins. A tag inside it does the same, so without a limit each nested tag triples the work.
  let depth = 0;
  class EmbeddedLanguages extends Array {
    filter(isUsable) {
      return super.filter((name) => depth < 2 && isUsable(name));
    }
    map(highlight) {
      depth++;
      try {
        return super.map(highlight);
      } finally {
        depth--;
      }
    }
  }
  for (const tag of ["style", "script"]) {
    const content = rule("xml", String.raw`/<${tag}(?=\s|>)/`).starts;
    if (!Array.isArray(content?.subLanguage)) throw new Error(`highlightjs-patch: ${tag} changed`);
    content.subLanguage = EmbeddedLanguages.from(content.subLanguage);
  }
}
