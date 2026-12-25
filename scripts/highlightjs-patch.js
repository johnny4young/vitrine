
// Appended by vendor-highlightjs.sh. The slow rules of the held Ruby and XML grammars change, and so
// do the C#, C++ and TypeScript rules that lose colors in 11.13.0. A grammar without the expected
// rule stops the bundle.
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

  // The rule that finds a function, and the one inside it that finds its name.
  const functionRules = (language, expected) => {
    const isExpected = (mode) => mode.returnBegin && String(mode.begin).includes(expected);
    const outer = hljs.getLanguage(language).contains.find(isExpected);
    const inner = outer?.contains.find(isExpected);
    if (!inner) throw new Error(`highlightjs-patch: ${language} has no rule ${expected}`);
    return [outer, inner];
  };

  // 11.11.1 accepts anything but `=` from the first `<` to the `(`, so `Task<T?> Get<T>(` is a
  // function. The length limit, and one scan per start, keep that linear.
  {
    const [declaration, title] = functionRules("csharp", String.raw`(<[^<>=]+>\s*)?\(`);
    const name = String.raw`[a-zA-Z]\w*`;
    const generic = String.raw`${name}\s*<[^=]{1,800}>\s*\(`;
    const first = String.raw`${name}(<${name}(\s*,\s*${name})*>)?(\[\])?\s+`;
    declaration.begin += String.raw`|\b${first}(${name}(\[\])?\s+){0,9}${generic}`;
    title.begin += `|${generic}`;
  }

  // 11.13.0 rejects keywords as function names, which includes `operator()`.
  for (const mode of functionRules("cpp", "|operator|")) {
    mode.begin = mode.begin.replace("|operator|", "|");
  }

  // 11.13.0 reads the type parameters of a function with a short list of rules. 11.11.1 used all
  // of them, so members, comments and numbers in `<T extends { id: string }>` had their colors.
  {
    const modes = hljs.getLanguage("typescript").contains;
    const typeParameters = modes
      .find((mode) => mode.label === "func.def")
      ?.contains.find((mode) => String(mode.begin) === "/</");
    if (!typeParameters) throw new Error("highlightjs-patch: typescript has no rule /</");
    const scopes = ["attr", "comment", "number", "property", "title.function", "variable.constant"];
    typeParameters.contains.push(
      ...modes.filter((mode) => scopes.includes(mode.scope ?? mode.className)),
    );
  }
}
