// @ts-check
// The quarry docs site. The pages come from ../docs and ../spec through sync.mjs; the sidebar order
// is here.
import { defineConfig, passthroughImageService } from 'astro/config';
import starlight from '@astrojs/starlight';

export default defineConfig({
	// The docs have no images to optimise, and sharp cannot be fetched in the Nix build.
	image: { service: passthroughImageService() },
	integrations: [
		starlight({
			title: 'quarry',
			description: 'Proxmox guests from Nix data, through an OpenTofu plan.',
			// The lockup holds the title as paths, so it replaces the title text.
			logo: { light: './src/assets/logo-light.svg', dark: './src/assets/logo-dark.svg', replacesTitle: true },
			lastUpdated: false,
			customCss: ['./src/styles/theme.css'],
			pagination: true,
			// Four groups (Diataxis): learn, do a task, look up a fact, understand. Then the decisions.
			sidebar: [
				{
					label: 'Start',
					items: [
						{ label: 'What quarry is', slug: 'index' },
						{ label: 'Install', slug: 'start/install' },
						{ label: 'Your first guests', slug: 'start/first-guests' },
					],
				},
				{
					label: 'Guides',
					items: [
						'guides/new-lxc',
						'guides/new-vm',
						'guides/non-nixos-vm',
						'guides/adopt-a-guest',
						'guides/update-the-inside',
						'guides/disks-and-filesystems',
						'guides/vm-disks',
						'guides/vm-root-file-system',
						'guides/networks',
						'guides/firewall',
						'guides/access',
						'guides/backups',
						'guides/storage-moves-ha',
						'guides/node-settings',
						'guides/nested',
						'guides/raw-layer',
						'guides/retire-a-guest',
					],
				},
				{
					label: 'Reference',
					items: [
						{ label: 'Options', slug: 'reference/options' },
						{ label: 'Commands', slug: 'reference/commands' },
						{ label: 'Checks and messages', slug: 'reference/checks' },
						{ label: 'Known issues', slug: 'reference/known-issues' },
					],
				},
				{
					label: 'Concepts',
					items: [
						{ label: 'How it works', slug: 'concepts/how-it-works' },
						{ label: 'Box and inside', slug: 'concepts/box-and-inside' },
						{ label: 'A deploy, traced', slug: 'concepts/deploy-trace' },
						{ label: 'Design', slug: 'concepts/design' },
					],
				},
				{
					label: 'Decisions',
					collapsed: true,
					items: [{ autogenerate: { directory: 'decisions' } }],
				},
			],
		}),
	],
});
