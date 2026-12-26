// Tidies the space between pieces of Blood code: indentation, spaces and blank lines.
//
// It never adds, removes or moves anything else, and it never joins or splits lines, because a line
// break ends a statement in Blood. Code it can't read, such as an unclosed bracket, is left alone.
//
// Some of the layout rules come from bloodfmt (https://github.com/devalade/bloodfmt). Its license is in LICENSE-bloodfmt.

/** Replace `start..end` of the source, which is always blank, with `text`. */
export interface Edit {
  start: number;
  end: number;
  text: string;
}

type Kind =
  | "word" // names, and the words that aren't in LEADS
  | "lead" // words in LEADS
  | "literal" // numbers, strings and characters
  | "comment"
  | "open" // ( [ {
  | "close" // ) ] }
  | "comma" // , ;
  | "arrow" // = => -> +=
  | "operator" // && == + and so on
  | "mark"; // everything else

interface Token {
  kind: Kind;
  text: string;
  start: number;
  end: number;
  /** Line breaks between the token before and this one. */
  breaks: number;
  /** Spaces right before it: its indentation when it starts a line. */
  spaces: number;
}

const INDENT = 4;
const CLOSER: Record<string, string> = { "(": ")", "[": "]", "{": "}" };
/** Words that start a clause of a signature. */
const CLAUSES = new Set(["needs", "fails", "where", "requires", "ensures"]);
/** Words that something else follows, so `(` or `-` after them isn't a call or a subtraction. */
const LEADS = new Set(["if", "while", "for", "in", "match", "return", "break", "else", "catch", "fail", "assert", "move", "mut"]);

/** Words with a `{ .. }` of their own. */
const BLOCKS = new Set(["match", "if", "for", "while", "loop", "try"]);

const WORD = /(?:r#)?[A-Za-z_]\w*/y;
const NUMBER = /0[xXoObB]\w+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d[\d_]*)?\w*/y;
const TUPLE_INDEX = /\d\w*/y;
const RAW_STRING = /r(#*)"[^]*?"\1/y;
const BYTES_OR_CHAR = /[bc]"(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)+'/y;
const COMMENT = /\/\/[^\r\n]*/y;
const ARROW = /=>|->|(?:<<|&&|\|\||\?\?|[-+*/%&|^])=(?![=>])|=(?!=)/y;
const OPERATOR = /==|!=|<=|<<|&&|\|\||\?\?|[-+*/%&|^]/y;
const MARK = /\.\.=|\.{1,3}|>>=?|>=|@#[0-9a-f]+|[:<>!~?@$]/y;

/** The changes that tidy `source`, or undefined when it can't be read. */
export function format(source: string): Edit[] | undefined {
  const tokens = read(source);
  if (!tokens) return undefined;
  const eol = source.includes("\r\n") ? "\r\n" : "\n";
  const edits: Edit[] = [];
  let at = 0;
  const put = (end: number, text: string) => {
    if (source.slice(at, end) !== text) edits.push({ start: at, end, text });
  };
  layout(tokens).forEach((gap, i) => {
    put(tokens[i].start, gap.replaceAll("\n", eol));
    at = tokens[i].end;
  });
  put(source.length, tokens.length ? eol : "");
  return edits;
}

// ---- Reading ----

function read(source: string): Token[] | undefined {
  const tokens: Token[] = [];
  const open: string[] = [];
  let at = 0;
  if (source.startsWith("#!")) {
    at = source.search(/\s*(?:[\r\n]|$)/);
    tokens.push({ kind: "comment", text: source.slice(0, at), start: 0, end: at, breaks: 0, spaces: 0 });
  }
  for (;;) {
    const start = skipBlank(source, at);
    if (start === source.length) return open.length ? undefined : tokens;
    const found = tokenAt(source, start);
    if (!found) return undefined;
    let [kind, end] = found;
    const text = source.slice(start, end);
    // In `job.match`, `match` is just a name.
    if (LEADS.has(text) && tokens.at(-1)?.text !== ".") kind = "lead";
    if (kind === "open") open.push(CLOSER[text]);
    if (kind === "close" && open.pop() !== text) return undefined;
    const lines = source.slice(at, start).split(/\r\n|\r|\n/);
    tokens.push({ kind, text, start, end, breaks: lines.length - 1, spaces: lines[lines.length - 1].length });
    at = end;
  }
}

function skipBlank(source: string, at: number): number {
  while (at < source.length && " \t\n\r\v\f".includes(source[at])) at++;
  return at;
}

/** The kind and the end of the token at `at`. It splits code the way the compiler's own reader does. */
function tokenAt(source: string, at: number): [Kind, number] | undefined {
  const match = (pattern: RegExp) => {
    pattern.lastIndex = at;
    return pattern.test(source) ? pattern.lastIndex : 0;
  };
  const char = source[at];
  if ("([{".includes(char)) return ["open", at + 1];
  if (")]}".includes(char)) return ["close", at + 1];
  if (",;".includes(char)) return ["comma", at + 1];
  if (char === '"') {
    const end = stringEnd(source, at);
    return end ? ["literal", end] : undefined;
  }
  let end = match(COMMENT);
  if (end) return ["comment", at + source.slice(at, end).trimEnd().length];
  // `pair.0.1` is two tuple indexes, not the number 0.1.
  const member = source[at - 1] === "." && source[at - 2] !== ".";
  if ((end = match(RAW_STRING) || match(BYTES_OR_CHAR) || match(member ? TUPLE_INDEX : NUMBER))) return ["literal", end];
  if ((end = match(WORD))) return ["word", end];
  if ((end = match(ARROW))) return ["arrow", end];
  if ((end = match(OPERATOR))) return ["operator", end];
  if ((end = match(MARK))) return ["mark", end];
  return undefined;
}

/** The end of the string that starts at `at`, or 0 if it never ends. `${..}` can hold any code, even more strings. */
function stringEnd(source: string, at: number): number {
  const quote = source.startsWith('"""', at) ? '"""' : '"';
  for (let i = at + quote.length; i < source.length; ) {
    if (source.startsWith(quote, i)) return quote === '"' && looksUnclosed(source, at, i) ? 0 : i + quote.length;
    if (source[i] === "\\" || source.startsWith("$$", i)) i += 2;
    else if (source.startsWith("${", i)) {
      const end = holeEnd(source, i + 2);
      if (!end) return 0;
      i = end;
    } else i++;
  }
  return 0;
}

/**
 * Leave out one closing quote and the code after it reads as a string that runs over several lines. It
 * gives itself away: something is stuck to the outside of its quotes, or it starts with something like `)`.
 */
function looksUnclosed(source: string, start: number, end: number): boolean {
  if (!/[\r\n]/.test(source.slice(start, end))) return false;
  return /[^\s([{=]/.test(source[start - 1] ?? "") || /[^\s)\]},;.?]/.test(source[end + 1] ?? "") || /[),\]};.]/.test(source[start + 1]);
}

function holeEnd(source: string, at: number): number {
  for (let depth = 1; ; ) {
    at = skipBlank(source, at);
    const found = at < source.length ? tokenAt(source, at) : undefined;
    if (!found || found[0] === "comment") return 0;
    if (source[at] === "{") depth++;
    if (source[at] === "}" && --depth === 0) return at + 1;
    at = found[1];
  }
}

// ---- Layout ----

/** An open bracket: how far to indent what's inside it, and the line that closes it. */
interface Bracket {
  inner: number;
  outer: number;
  /** Code follows it on its own line, as in `((a == b)`, so the lines inside are one expression. */
  hanging: boolean;
}

/**
 * How a line relates to the one above: it starts something new, it carries on, or it carries on with
 * an operator or a clause, whose `{` belongs to the whole statement.
 */
type Carry = "no" | "yes" | "led";

/** The blank text that belongs before each token. */
function layout(tokens: Token[]): string[] {
  const gaps: string[] = [];
  const brackets: Bracket[] = [];
  const close = () => brackets.pop()?.outer ?? 0;
  /** What the end of the line above says about this one. */
  let dangling: Carry = "no";
  let afterOpen = true;
  /** The indentation, in the source, of the last line that started something new. */
  let above = 0;

  for (let start = 0; start < tokens.length; ) {
    const end = lineEnd(tokens, start);
    const first = tokens[start];
    let indent = brackets.at(-1)?.inner ?? 0;
    let carry: Carry = "no";
    let i = start;
    if (first.kind === "close") {
      for (; i < end && tokens[i].kind === "close"; i++) indent = close();
    } else {
      // A comment goes with the code below it.
      let code = start;
      while (code < tokens.length && tokens[code].kind === "comment") code = lineEnd(tokens, code);
      if (code < tokens.length && tokens[code].kind !== "close") {
        carry = continues(tokens, code, above, brackets.at(-1)?.hanging ?? false);
      }
      if (carry === "no") carry = dangling;
      if (carry !== "no") indent++;
    }

    const blank = first.breaks > 1 && !afterOpen && first.kind !== "close";
    gaps.push((start ? "\n" : "") + (blank ? "\n" : "") + " ".repeat(indent * INDENT));
    for (let j = start + 1; j < end; j++) gaps.push("");
    spaceOut(tokens, gaps, start, end);

    let last = end - 1;
    if (tokens[last].kind === "comment") last--;
    if (last >= start) {
      let base = indent;
      let fewest = brackets.length;
      // In `&& match x {` the bracket belongs to the match, not to the statement above.
      const ownsBlock = tokens.slice(start, last).some(({ text }) => BLOCKS.has(text));
      for (let j = start; j <= last; j++) {
        const { kind, text } = tokens[j];
        if (kind === "open") {
          const ofStatement = text === "{" && j === last && carry === "led" && base === indent && !ownsBlock;
          brackets.push(
            ofStatement
              ? { inner: indent, outer: indent - 1, hanging: false }
              : { inner: base + 1, outer: base, hanging: text !== "{" && j < last },
          );
        } else if (kind === "close" && j >= i) {
          base = Math.min(base, close());
          fewest = Math.min(fewest, brackets.length);
        }
      }
      const { kind, text } = tokens[last];
      afterOpen = kind === "open";
      if (brackets.length !== fewest) dangling = "no";
      else if (kind === "operator") dangling = "led";
      else if (kind === "arrow" || text === ".") dangling = carry === "led" ? "led" : "yes";
      else dangling = "no";
      if (carry === "no") above = first.spaces;
    } else afterOpen = false;
    start = end;
  }
  return gaps;
}

/** The index after the last token on the line that starts at `start`. */
function lineEnd(tokens: Token[], start: number): number {
  let end = start + 1;
  while (end < tokens.length && !tokens[end].breaks) end++;
  return end;
}

/** Whether the line that starts at `at` carries on the statement above it, judging by how it starts. */
function continues(tokens: Token[], at: number, above: number, hanging: boolean): Carry {
  const first = tokens[at];
  const next = tokens[at + 1];
  if (!next || next.breaks) return "no";
  // `needs { .. }` is a clause; `needs: 1` is a field with that name.
  if (CLAUSES.has(first.text)) return /^[:,.)]$/.test(next.text) || next.kind === "arrow" ? "no" : "led";
  if (hanging) return "no";
  if (first.text === "is" || first.kind === "arrow") return "led";
  // Both of these can go either way, so follow the writer.
  if (first.text === "else" || first.text === "catch") return first.spaces > above ? "yes" : "no";
  if (first.text === "|") return next.spaces && first.spaces > above ? "led" : "no";
  // `-x`, `|x| ..` and `|| ..` start something new.
  if (first.kind === "operator") return next.spaces && !(first.text === "||" && /^(?:\{|->)$/.test(next.text)) ? "led" : "no";
  // `.method()` carries on; `.Variant` is a value of its own.
  if (first.text === "." && !next.spaces) return /^[a-z_0-9]/.test(next.text) ? "yes" : "no";
  return "no";
}

/** Sets the spaces between the tokens of one line. */
function spaceOut(tokens: Token[], gaps: string[], start: number, end: number): void {
  let inPipes = false; // between the pipes of `|x| x + 1`
  let wasBinary = false;
  for (let i = start; i < end; i++) {
    const token = tokens[i];
    const before = tokens[i - 1];
    const evenly = !!token.spaces === (i + 1 === end || !!tokens[i + 1].spaces);
    let binary = token.kind === "operator" && i > start && endsValue(before) && evenly;
    if (token.text === "|") {
      if (inPipes) binary = inPipes = false;
      else if (!binary) inPipes = true;
    }
    if (i > start) gaps[i] = " ".repeat(spacesBetween(before, token, wasBinary, binary));
    wasBinary = binary;
  }
}

function endsValue(token: Token): boolean {
  return token.kind === "literal" || token.kind === "close" || token.text === "?" || token.kind === "word";
}

function spacesBetween(left: Token, right: Token, leftBinary: boolean, rightBinary: boolean): number {
  const asWritten = right.spaces ? 1 : 0;
  if (right.kind === "comment") return right.spaces || 1; // they may be lined up
  // These spaces can change what the code means: next to a dot, between a tag and its string, and
  // after a `-` or `|` that starts a line. All of them stay as written.
  if (left.text.startsWith(".") || right.text.startsWith(".")) return asWritten;
  if (right.kind === "comma" || right.text === ")" || right.text === "]") return 0;
  if (left.text === "(" || left.text === "[" || left.text === "@") return 0;
  if (left.text === "{" && right.text === "}") return 0;
  if (left.text === "{" || right.text === "}" || left.kind === "comma") return 1;
  if (left.text === ":") return right.text === ":" || right.text === "<" ? asWritten : 1; // `::<` is one thing
  if (right.text === ":") return 0;
  if (left.kind === "arrow" || leftBinary || rightBinary) return 1;
  // `| =` and `|=` differ, so don't move an arrow away from an operator.
  if (right.kind === "arrow") return left.kind === "operator" || left.kind === "mark" ? asWritten : 1;
  if (right.text === "{") return left.kind === "operator" || (left.kind === "mark" && left.text !== ">") ? asWritten : 1;
  if (left.text === "}" && (right.kind === "word" || right.kind === "lead" || right.kind === "literal")) return 1;
  if (left.kind === "lead" && (right.kind === "open" || right.kind === "literal")) return 1;
  return asWritten;
}
