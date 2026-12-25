
// Appended by vendor-highlightjs.sh. JSX has `<Script />` and `<style />` without a closing
// tag; the stock XML grammar would read all the markup after them as JavaScript or CSS.
for (const mode of hljs.getLanguage("xml").contains) {
  const tag = /^<(script|style)/.exec(mode.begin?.source)?.[1];
  if (tag) mode.begin = new RegExp(`<${tag}(?=\\s|>)(?![^<>]*(?:=>[^<>]*)*/>)`);
}
