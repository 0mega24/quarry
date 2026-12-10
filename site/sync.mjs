// Copies the docs pages into Starlight's content folder. docs/ stays the one source: this adds the
// front matter Starlight needs (the title, from the first "# " line) and turns links between .md files
// into site links. It also appends the generated parts: the option list (made from lib/schema.nix by
// site/default.nix), the check messages (from the bad test fixtures) and the make targets (from the
// Makefile). Usage: node sync.mjs [options.md], from the site folder.
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join, posix, relative } from 'node:path';

const root = join(import.meta.dirname, '..');
const out = join(import.meta.dirname, 'src/content/docs');

// Source file (from the repo root) -> page slug. Guides and decisions are added by folder below.
const pages = new Map([
	['docs/introduction.md', 'index'],
	['docs/how-it-works.md', 'concepts/how-it-works'],
	['docs/box-and-inside.md', 'concepts/box-and-inside'],
	['docs/deploy-trace.md', 'concepts/deploy-trace'],
	['docs/first-guests.md', 'start/first-guests'],
	['docs/reference/commands.md', 'reference/commands'],
	['docs/reference/checks.md', 'reference/checks'],
	['docs/reference/options-intro.md', 'reference/options'],
	['docs/design.md', 'concepts/design'],
	['docs/install.md', 'start/install'],
	['docs/known-issues.md', 'reference/known-issues'],
]);
const folder = (dir, prefix) => {
	if (!existsSync(join(root, dir))) return;
	for (const f of readdirSync(join(root, dir)).sort()) {
		if (f.endsWith('.md')) pages.set(`${dir}/${f}`, `${prefix}/${f.slice(0, -3)}`);
	}
};
folder('docs/guides', 'guides');
folder('spec/decisions', 'decisions');

// A link from one page to another .md file becomes a link to that page on the site.
const link = (from, target) => {
	const [path, hash = ''] = target.split('#');
	const file = posix.normalize(posix.join(posix.dirname(from), path));
	const slug = pages.get(file);
	if (slug === undefined) throw new Error(`${from}: link to ${target}, which is not a page`);
	const there = slug === 'index' ? '' : `${slug}/`;
	const here = pages.get(from) === 'index' ? '' : `${pages.get(from)}/`;
	const rel = posix.relative(here || '.', there || '.') || '.';
	return `${rel}/${hash ? `#${hash}` : ''}`.replace(/^\.\/\//, './');
};

const write = (slug, title, body) => {
	const file = join(out, `${slug}.md`);
	mkdirSync(dirname(file), { recursive: true });
	writeFileSync(file, `---\ntitle: ${JSON.stringify(title)}\n---\n\n${body.trimStart()}`);
};

// Each bad fixture's "# expect:" line is the message of one check, tested by make test. Type errors
// from the module system (no "subject: " start) are left out: the option list gives the types.
const checkMessages = () => {
	const dir = join(root, 'tests/fixtures/bad');
	const lines = readdirSync(dir)
		.filter((f) => f.endsWith('.nix'))
		.map((f) => readFileSync(join(dir, f), 'utf8').match(/^# expect: (.+)$/m)?.[1])
		.filter((m) => m && /^[a-z][^:"]*: /.test(m))
		.sort()
		.map((m) => `- \`${m}\``);
	return `## Messages\n\nThe text of each check, from the test fixtures (so the names are the fixtures' names). Generated from \`tests/fixtures/bad\` when this site is built.\n\n${lines.join('\n')}`;
};

// The "target: ## help" lines of the Makefile, as make help prints them.
const makeTargets = () => {
	const rows = [...readFileSync(join(root, 'Makefile'), 'utf8').matchAll(/^([a-z-]+):.*?## (.+)$/gm)];
	return `## Make targets\n\nFor work on quarry itself, in a clone of the repo. Generated from the \`Makefile\` when this site is built.\n\n| Target | What it does |\n|---|---|\n${rows.map(([, t, d]) => `| \`make ${t}\` | ${d} |`).join('\n')}`;
};

const options = process.argv[2];
const generated = {
	'reference/options': () => (options ? readFileSync(options, 'utf8') : ''),
	'reference/checks': checkMessages,
	'reference/commands': makeTargets,
};
rmSync(out, { recursive: true, force: true });
for (const [src, slug] of pages) {
	const text = readFileSync(join(root, src), 'utf8');
	const m = text.match(/^# (.+)\n/m);
	if (!m) throw new Error(`${src}: no "# title" line`);
	const body = text
		.slice(m.index + m[0].length)
		.replace(/\]\((?!https?:|#|\/)([^)\s]+\.md(?:#[^)\s]*)?)\)/g, (_, t) => `](${link(src, t)})`);
	const extra = generated[slug]?.() ?? '';
	write(slug, m[1], extra ? `${body.trimEnd()}\n\n${extra}\n` : body);
}
console.log(`synced ${pages.size} pages to ${relative(root, out)}`);
