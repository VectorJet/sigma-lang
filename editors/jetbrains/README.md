# JetBrains IDEs

IntelliJ IDEA, CLion, GoLand, RustRover and the other JetBrains IDEs do not
ship a Sigma lexer, but they can import a TextMate grammar through the
**TextMate Bundles** plugin (Settings > Plugins > Marketplace).

1. Install *TextMate Bundles*.
2. Settings > Editor > TextMate Bundles > **+**, and choose this directory
   (`editors/jetbrains/Sigma.tmBundle`).
3. Settings > Editor > File Types > *Sigma*, and add the patterns `*.sig`,
   `*.sigs` and `*.sigma` (the bundle registers the syntax; the file type
   association is per IDE).
4. Reopen the files.

`Sigma.tmBundle/Syntaxes/Sigma.tmLanguage` is the XML-plist form of
`editors/vscode/syntaxes/sigma.tmLanguage.json`; regenerate it from that
file when the grammar changes.
