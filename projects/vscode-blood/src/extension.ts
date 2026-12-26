// Colours come from the grammar in syntaxes/, and formatting from format.ts. The rest comes from the
// compiler's own language server, `blood lsp`, which this file starts for each Blood project you open
// a file from.
//
// `blood lsp` only understands the folder that holds package.blood. Started on a folder with several
// projects inside, it answers nothing. So every project gets a server of its own.

import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { basename, delimiter, dirname, join } from "node:path";
import { commands, languages, Range, TextEdit, Uri, window, workspace, type ExtensionContext, type TextDocument } from "vscode";
import { LanguageClient } from "vscode-languageclient/node";
import { format } from "./format";

/** The running servers, by project folder. */
const clients = new Map<string, LanguageClient>();
let warned = false;

export function activate(context: ExtensionContext): void {
  const serveAll = () => workspace.textDocuments.forEach(serve);
  // A file that's already open becomes part of a project when a package.blood appears above it.
  const manifests = workspace.createFileSystemWatcher("**/package.blood", false, true, true);
  context.subscriptions.push(
    manifests,
    // VS Code uses this for whole files too.
    languages.registerDocumentRangeFormattingEditProvider("blood", { provideDocumentRangeFormattingEdits: tidy }),
    manifests.onDidCreate(serveAll),
    workspace.onDidOpenTextDocument(serve),
    workspace.onDidGrantWorkspaceTrust(serveAll),
    commands.registerCommand("blood.restart", async () => {
      await deactivate();
      serveAll();
    }),
  );
  serveAll();
}

export async function deactivate(): Promise<void> {
  const running = [...clients.values()];
  clients.clear();
  warned = false;
  await Promise.allSettled(running.map((client) => client.dispose()));
}

/** The changes that tidy the part of `document` in `range`. None if the code can't be read yet. */
function tidy(document: TextDocument, range: Range): TextEdit[] {
  return (format(document.getText()) ?? [])
    .map(({ start, end, text }) => TextEdit.replace(new Range(document.positionAt(start), document.positionAt(end)), text))
    .filter((edit) => range.contains(edit.range.end));
}

/** Starts a server for the project `document` belongs to, unless it has one already. */
function serve(document: TextDocument): void {
  if (!workspace.isTrusted || document.languageId !== "blood" || document.uri.scheme !== "file") return;
  const root = projectOf(document.uri.fsPath);
  if (!root || clients.has(root)) return;

  const command = findBlood();
  if (!command) {
    if (!warned) window.showErrorMessage("Can't find Blood, so you'll only get colours and formatting. Install it or set blood.path, then run Blood: Restart Language Server.");
    warned = true;
    return;
  }

  const name = basename(root);
  const uri = Uri.file(root);
  const client = new LanguageClient(
    "blood",
    `Blood (${name})`,
    { command, args: ["lsp"], options: { cwd: root } },
    {
      documentSelector: [{ scheme: "file", language: "blood", pattern: { baseUri: uri.toString(), pattern: "**/*" } }],
      workspaceFolder: { uri, name, index: 0 },
    },
  );
  clients.set(root, client);
  // If it fails, the client library shows the error itself.
  client.start().catch(() => {});
}

/** The nearest folder above `file` that holds a package.blood. */
function projectOf(file: string): string | undefined {
  for (let folder = dirname(file); ; folder = dirname(folder)) {
    if (existsSync(join(folder, "package.blood"))) return folder;
    if (folder === dirname(folder)) return undefined;
  }
}

/** The `blood` program: the blood.path setting, else the first on PATH, else the usual install folder. */
function findBlood(): string | undefined {
  const configured = workspace.getConfiguration("blood").get<string>("path");
  if (configured) return configured;
  const folders = (process.env.PATH ?? "").split(delimiter).filter(Boolean);
  return [...folders, join(homedir(), ".blood", "bin")].map((folder) => join(folder, "blood")).find(existsSync);
}
