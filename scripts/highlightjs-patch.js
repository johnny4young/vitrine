
// Appended by vendor-highlightjs.sh. The slow rules of comments, of the held Ruby and XML grammars
// and of nginx and Erlang change, and so do the C#, C++ and TypeScript rules that lose colors in
// 11.13.0. A grammar without the expected rule stops the bundle.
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

  // Replaces a rule at any depth of a grammar.
  const replaceRule = (language, from, to) => {
    let found = false;
    const seen = new Set();
    const visit = (mode) => {
      if (typeof mode !== "object" || mode === null || seen.has(mode)) return;
      seen.add(mode);
      for (const [key, value] of Object.entries(mode)) {
        if ((value?.source ?? value) !== from) visit(value);
        else [mode[key], found] = [to, true];
      }
    };
    visit(hljs.getLanguage(language).contains);
    if (!found) throw new Error(`highlightjs-patch: ${language} has no rule ${from}`);
  };

  // Each letter of a long run read the rest of the run. No real name is longer than these limits.
  const nginxName = String.raw`[a-zA-Z_]\w*`;
  const shortNginxName = String.raw`[a-zA-Z_]\w{0,255}`;
  for (const [from, to] of [
    [String.raw`${nginxName}(?=\s+\{)`, String.raw`${shortNginxName}(?=\s+\{)`],
    [String.raw`(?=${nginxName}\s)`, String.raw`(?=${shortNginxName}\s)`],
    ["([a-z]+):/", "([a-z]{1,255}):/"],
    [String.raw`([a-z\-]+\.)+\*`, String.raw`([a-z\-]{1,63}\.){1,8}\*`],
  ]) {
    replaceRule("nginx", from, to);
  }
  const atom = "[a-z'][a-zA-Z0-9_']*";
  const shortAtom = "[a-z'][a-zA-Z0-9_']{0,255}";
  for (const end of ["", String.raw`\(`]) {
    replaceRule(
      "erlang",
      `(${atom}:${atom}|${atom})${end}`,
      `(${shortAtom}:${shortAtom}|${shortAtom})${end}`,
    );
  }
  // A run of quotes opens one string at its start, not one at each quote.
  const tripleQuoted = String.raw`"""("*)(?!")[\s\S]*?"""\1`;
  replaceRule("erlang", tripleQuoted, `(?<!")${tripleQuoted}`);

  // Every comment looks for tags and prose, and each space of a long run read the rest of the run.
  // The shared comment modes are frozen, so the rules change when a grammar is compiled.
  {
    const [tag, prose] = hljs.COMMENT("", "").contains.map((mode) => String(mode.begin));
    if (!tag?.startsWith("[ ]*(?=") || !prose?.startsWith("[ ]+(")) {
      throw new Error("highlightjs-patch: comments have no rule for tags and prose");
    }
    const oncePerRun = new Map([
      [tag, tag.replace("[ ]*", "(?:(?<! )[ ]+)?")],
      [prose, `(?<! )${prose}`],
    ]);
    const patchComments = (mode) => {
      if (oncePerRun.has(mode.begin)) mode.begin = oncePerRun.get(mode.begin);
    };
    for (const language of hljs.listLanguages().map(hljs.getLanguage)) {
      language.compilerExtensions = [...(language.compilerExtensions ?? []), patchComments];
    }
  }

  // Highlight.js can write "\n" in place of the "\r" of a "\r\n", which adds a row and moves line
  // redactions off their text. Give it "\n" for every line break, and put the breaks back.
  const lineBreaks = /\r\n|[\n\r\u2028\u2029]/g;
  for (const name of ["highlight", "highlightAuto"]) {
    const original = hljs[name];
    hljs[name] = (code, options) => {
      const breaks = code.match(lineBreaks) ?? [];
      const result = original(code.replace(lineBreaks, "\n"), options);
      let index = 0;
      result.value = result.value.replace(/\n/g, () => breaks[index++]);
      return result;
    };
  }
}
