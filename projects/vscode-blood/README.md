# Blood for VS Code

A small VS Code extension for this lab. It gives you:

- **Colours**, from Blood's official grammar, and Blood's icon on `.blood` files.
- **Formatting** when you save: indentation, spaces and blank lines.
- **Errors as you type, types on hover, go to definition and the outline**, from `blood lsp`, the language
  server built into the compiler. Go to definition works for your own code, not the standard library.

It has no autocomplete or find references, because `blood lsp` 0.0.21 doesn't have them.

## Install

```sh
npm install
npm run package
code --install-extension blood-lab.vsix
```

Then reload VS Code. If you change the code, run the last two commands again.

## Formatting

Blood 0.0.21 has no formatter of its own, so this one is ours. Saving a `.blood` file tidies it. You can also run
**Format Document** or **Format Selection** from the Command Palette.

- It only changes blank space. It never joins or splits lines, because a line break ends a statement in Blood, so
  wrapping a long line is up to you.
- If the code isn't finished, such as a missing `}` or `"`, it leaves the file alone until it is.
- To stop it running on save, add this to your VS Code settings:

  ```json
  "[blood]": { "editor.formatOnSave": false }
  ```

## Good to know

- Errors and hover need a `package.blood` in the file's folder or one above it. Other `.blood` files only get colours and formatting.
- They also need a folder you've told VS Code you trust.
- Errors only show in files you have open. Run `blood check` to check the whole project.
- If a file changes outside VS Code, the errors you see may be out of date until your next edit.
- The extension looks for Blood on your PATH, then in `~/.blood/bin`. To use another copy, set `blood.path`, then
  run **Blood: Restart Language Server** from the Command Palette. Do the same if the server gets stuck.
- Projects that share a `workspace.blood` can show the same error twice. The assignments don't use one.

## How it works

| File | What it does |
| --- | --- |
| `package.json` | Tells VS Code about `.blood` files, the colours, the setting and the command |
| `syntaxes/blood.tmLanguage.json` | The colour rules |
| `language-configuration.json` | Brackets, comments and indentation |
| `icons/blood.svg` | The file icon: the drop from the logo on [blood-lang.org](https://blood-lang.org/) |
| `src/extension.ts` | Starts one `blood lsp` for each project you open, and connects the formatter |
| `src/format.ts` | The formatter. `npm test` runs its tests |

The colour rules, their license and `language-configuration.json` are copied unchanged from
[`editors/textmate`](https://github.com/anomalyco/blood/tree/v0.0.21/editors/textmate) in Blood 0.0.21. When you move
to a newer Blood, copy them again from that version.

Some of the formatter's layout rules come from [bloodfmt](https://github.com/devalade/bloodfmt), under the MIT license in
`src/LICENSE-bloodfmt`.
