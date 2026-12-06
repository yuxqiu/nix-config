# The inline and display math snippets of the languages with math, by
# dev.languages name: snippet name -> { prefix; description; body; }, the
# shape of a VS Code snippet file, which Zed reads too. Bodies are in LSP
# snippet syntax (read by VS Code, Zed and LuaSnip's parser). `$1` is the cursor
# inside the delimiters, `$0` where Tab leaves it. Display math puts the
# delimiters on their own lines. The leading underscore keeps import-tree
# from loading this file as a module.
lib:
let
  # A literal in LSP snippet syntax: `\`, `$` and `}` are escaped.
  snippetText = lib.escape [
    "\\"
    "$"
    "}"
  ];

  mkMathSnippets =
    { inline, display }:
    {
      "Insert Inline Math" = {
        prefix = "im";
        description = "Inline math ${inline.open} … ${inline.close}";
        body = [ "${snippetText inline.open}$1${snippetText inline.close}$0" ];
      };
      "Insert Display Math" = {
        prefix = "dm";
        description = "Display math ${display.open} … ${display.close}";
        body = [
          (snippetText display.open)
          "\t$1"
          "${snippetText display.close}$0"
        ];
      };
    };
in
{
  latex = mkMathSnippets {
    inline = {
      open = "$";
      close = "$";
    };
    display = {
      open = "\\[";
      close = "\\]";
    };
  };
  # TeX math as rendered by GitHub, Obsidian and KaTeX-based previews.
  markdown = mkMathSnippets {
    inline = {
      open = "$";
      close = "$";
    };
    display = {
      open = "$$";
      close = "$$";
    };
  };
  # Typst has one math delimiter: `$x$` is inline, and whitespace after the
  # opening and before the closing `$` makes it a block, which the display
  # snippet's line breaks provide.
  typst = mkMathSnippets {
    inline = {
      open = "$";
      close = "$";
    };
    display = {
      open = "$";
      close = "$";
    };
  };
}
