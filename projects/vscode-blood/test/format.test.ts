import assert from "node:assert/strict";
import { test } from "node:test";
import { format } from "../src/format.ts";

/** The source after formatting, or undefined when the formatter leaves it alone. */
function tidy(source: string): string | undefined {
  const edits = format(source);
  if (!edits) return undefined;
  for (const { start, end } of edits) assert.equal(source.slice(start, end).trim(), "", "only blank space may change");
  return edits.reduceRight((text, { start, end, text: blank }) => text.slice(0, start) + blank + text.slice(end), source);
}

/** Checks that `messy` becomes `neat`, and that neat code stays as it is. */
function check(name: string, messy: string, neat: string): void {
  test(name, () => {
    assert.equal(tidy(messy), neat);
    assert.equal(tidy(neat), neat);
  });
}

check(
  "indents what is inside brackets",
  "namespace cafe\npub fn price(s: Size) -> u64 {\nmatch s {\n  .Small => 3\n        .Large => {\n5\n}\n}\n  }\n",
  "namespace cafe\npub fn price(s: Size) -> u64 {\n    match s {\n        .Small => 3\n        .Large => {\n            5\n        }\n    }\n}\n",
);
check("spaces out operators, commas and braces", "let t=a+b*2 ;f( x,y )\nlet r=Row{a:1,b : [ 1,2 ]}\n", "let t = a + b * 2; f(x, y)\nlet r = Row { a: 1, b: [1, 2] }\n");
check("indents the rest of a statement", "let ok = a\n&& b\nlet v = xs\n.map(f)\n.len()\nlet n =\n5\n", "let ok = a\n    && b\nlet v = xs\n    .map(f)\n    .len()\nlet n =\n    5\n");
check(
  "puts the body of a split condition level with it",
  "if a\n&& b {\nc()\n}\nassert ok\n&& match x {\n.A => true\n}\n",
  "if a\n    && b {\n    c()\n}\nassert ok\n    && match x {\n        .A => true\n    }\n",
);
check(
  "indents needs and fails",
  "pub fn main()\nneeds { std.sys.Stdio }\nfails { std.sys.IoError }\n{\nrun()?\n}\n",
  "pub fn main()\n    needs { std.sys.Stdio }\n    fails { std.sys.IoError }\n{\n    run()?\n}\n",
);
check("keeps one blank line at most, and none at the edges", "\n\nlet a = 1\n\n\n\nlet b = 2\nif a {\n\nb\n\n}\n\n\n", "let a = 1\n\nlet b = 2\nif a {\n    b\n}\n");
check("indents a comment like the code below it", "if a {\n// first\nb // second\n   // last\n}", "if a {\n    // first\n    b // second\n    // last\n}\n");
check("keeps Windows line ends", "if a {\r\nb\r\n}\r\n", "if a {\r\n    b\r\n}\r\n");
check("leaves an empty file empty", " \n\n", "");

test("never touches spaces that mean something", () => {
  for (const line of ["a\n-x", "a\n-{ b }", "a\n|{ b }| c", "a\n    - x", "f(-1, a - 1)", "xs.map(|x| x + 1)", "for i in 0..=8 { }", "assert .Some(1) == y", 'sql"a"', "pair.0.1", "1e-3", "name::<T>(x)", "job.match[0]", "Vec<Vec<u64>>"]) {
    const source = `${line}\n`.replace("{ }", "{}");
    assert.equal(tidy(source), source);
  }
});

test("never touches text", () => {
  for (const line of ['"a  ,b"', "'  '", '"${f("x  ,y")}  $z"', 'r#"a "  ,b"#', '"""\n   a  ,b\n      """', '"one  ,\ntwo"', "// a  ,b", "/// a  ,b"]) {
    assert.equal(tidy(`${line}\n`), `${line}\n`);
  }
});

test("leaves half-typed code alone", () => {
  for (const source of ["fn f( {\n", "}\n", "if a {\n", 'let a = "x\nlet b = 1\n', 'f("a)\n  g("b")\n', 'f("a,\n  "b", "c")\n', "let a = `x`\n"]) {
    assert.equal(tidy(source), undefined, source);
  }
});
