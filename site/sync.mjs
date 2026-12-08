// Copies the docs pages into Starlight's content folder. docs/ stays the one source: this adds the
// front matter Starlight needs (the title, from the first "# " line) and turns links between .md files
// into site links. Usage: node sync.mjs [options.md], from the site folder.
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
	['docs/design.md', 'reference/design-rules'],
	['docs/known-issues.md', 'reference/known-issues'],
]);
const folder = (dir, prefix) => {
	if (!existsSync(join(root, dir))) return;
	for (const f of readdirSync(join(root, dir)).sort()) {
		if (f.endsWith('.md')) pages.set(`${dir}/${f}`, `${prefix}/${f.slice(0, -3)}`);
	}
};
folder('docs/guides', 'guides');
folder('spec/decisions', 'reference/decisions');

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

const options = process.argv[2];
rmSync(out, { recursive: true, force: true });
for (const [src, slug] of pages) {
	const text = readFileSync(join(root, src), 'utf8');
	const m = text.match(/^# (.+)\n/m);
	if (!m) throw new Error(`${src}: no "# title" line`);
	const body = text
		.slice(m.index + m[0].length)
		.replace(/\]\((?!https?:|#|\/)([^)\s]+\.md(?:#[^)\s]*)?)\)/g, (_, t) => `](${link(src, t)})`);
	// The option list is generated from lib/schema.nix at build time and follows the intro.
	const extra = slug === 'reference/options' && options ? `\n\n${readFileSync(options, 'utf8')}` : '';
	write(slug, m[1], body + extra);
}
console.log(`synced ${pages.size} pages to ${relative(root, out)}`);
