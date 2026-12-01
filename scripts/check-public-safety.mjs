#!/usr/bin/env node
/**
 * Fails when a tracked file, a commit message or a pull request's text names
 * something that must stay private: internal services, repositories and
 * infrastructure, customers, people.
 *
 * The terms themselves cannot live in this public repository — a list of the
 * names we keep out of it would publish exactly those names, and hashing them
 * does not help, since anyone can hash a list of candidate names and compare.
 * So they are read from outside the tree, one per line (blank lines and lines
 * starting with `#` ignored):
 *
 *   - the `PUBLIC_SAFETY_DENYLIST` environment variable (CI: a repository
 *     secret of the same name), and/or
 *   - a `.public-safety-denylist` file at the repository root (gitignored).
 *
 * A term matches case-insensitively anywhere in a line, and also with spaces
 * and punctuation squeezed out of both, so "Some Name", "some-name" and
 * "SomeName" are all caught by the term `somename`. A line that genuinely needs
 * a matching word for another reason (a common word that is also a name) can
 * carry the marker `public-safety: allow` anywhere on it.
 *
 * With no terms available the check is skipped with a notice — pull requests
 * from forks get no secrets, and their authors do not know the names it looks
 * for. Set `PUBLIC_SAFETY_REQUIRED=1` to fail instead (pushes to main do).
 *
 * Usage:
 *   node scripts/check-public-safety.mjs                 tracked files
 *   node scripts/check-public-safety.mjs --commits A..B  also those commit messages
 *   node scripts/check-public-safety.mjs --env-text PR_TEXT
 *                                                        also the text in $PR_TEXT
 */
import { execFileSync } from "node:child_process";
import { existsSync, lstatSync, readFileSync } from "node:fs";
import path from "node:path";

const ROOT = execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
const DENYLIST_FILE = path.join(ROOT, ".public-safety-denylist");
const ALLOW_MARKER = "public-safety: allow";
/** Internal ticket references carry no secret, but mean nothing to the public. */
const TICKET_PATTERN = /\b(?:AIA|MEET)-\d+\b/;

const say = (line) => process.stdout.write(`${line}\n`);
const complain = (line) => process.stderr.write(`${line}\n`);

const squash = (s) => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");

function loadTerms() {
  const sources = [process.env.PUBLIC_SAFETY_DENYLIST ?? ""];
  if (existsSync(DENYLIST_FILE)) sources.push(readFileSync(DENYLIST_FILE, "utf8"));
  const terms = new Set();
  for (const line of sources.join("\n").split(/[\r\n]+/)) {
    const term = line.trim();
    if (term && !term.startsWith("#")) terms.add(term.toLowerCase());
  }
  return [...terms].map((term) => ({ term, squashed: squash(term) }));
}

function parseArgs(argv) {
  const out = { commits: null, envText: [] };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--commits") out.commits = argv[++i];
    else if (argv[i] === "--env-text") out.envText.push(argv[++i]);
    else throw new Error(`unknown argument: ${argv[i]}`);
  }
  return out;
}

/** Index of the first term on `line`, or null. Only the index is ever printed. */
function matchLine(line, terms) {
  if (line.includes(ALLOW_MARKER)) return null;
  if (TICKET_PATTERN.test(line)) return "ticket reference";
  const lower = line.toLowerCase();
  const squashed = squash(line);
  for (let i = 0; i < terms.length; i++) {
    const { term, squashed: sq } = terms[i];
    if (lower.includes(term) || (sq.length >= 4 && squashed.includes(sq))) return `term #${i + 1}`;
  }
  return null;
}

function scanText(label, text, terms, findings) {
  const lines = text.split("\n");
  for (let n = 0; n < lines.length; n++) {
    const hit = matchLine(lines[n], terms);
    if (hit) findings.push(`${label}:${n + 1}: ${hit}`);
  }
}

function trackedFiles() {
  return execFileSync("git", ["ls-files", "-z"], { cwd: ROOT, encoding: "utf8" })
    .split("\0")
    .filter(Boolean);
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const terms = loadTerms();
  if (terms.length === 0) {
    const message =
      "public-safety: no denylist (PUBLIC_SAFETY_DENYLIST or .public-safety-denylist); only ticket references are checked.";
    if (process.env.PUBLIC_SAFETY_REQUIRED === "1") {
      complain(`${message} PUBLIC_SAFETY_REQUIRED is set, failing.`);
      process.exit(1);
    }
    complain(message);
  }

  const findings = [];
  for (const file of trackedFiles()) {
    const abs = path.join(ROOT, file);
    // Deleted in the working tree, a symlink, or a gitlink: nothing of ours to read.
    if (!existsSync(abs) || !lstatSync(abs).isFile()) continue;
    const buf = readFileSync(abs);
    if (buf.includes(0)) continue; // binary
    scanText(file, buf.toString("utf8"), terms, findings);
    scanText(`${file} (path)`, file, terms, findings);
  }
  if (args.commits) {
    const log = execFileSync("git", ["log", "--format=%H%x00%B%x01", args.commits], {
      cwd: ROOT,
      encoding: "utf8",
    });
    for (const entry of log.split("\x01")) {
      const [sha, body] = entry.trim().split("\0");
      if (sha) scanText(`commit ${sha.slice(0, 10)}`, body ?? "", terms, findings);
    }
  }
  for (const name of args.envText) scanText(`$${name}`, process.env[name] ?? "", terms, findings);

  if (findings.length > 0) {
    // The matched term is never echoed: CI logs of a public repository are public.
    complain(`public-safety: ${findings.length} line(s) name something that must stay private:`);
    for (const f of findings) complain(`  ${f}`);
    complain(
      `Rewrite them, or add "${ALLOW_MARKER}" to a line that genuinely needs the word. ` +
        "Terms are numbered in the order of the denylist.",
    );
    process.exit(1);
  }
  say(`public-safety: clean (${terms.length} term(s) checked).`);
}

main();
