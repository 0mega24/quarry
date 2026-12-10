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
			logo: { src: './src/assets/logo.svg' },
			lastUpdated: false,
			customCss: ['./src/styles/theme.css'],
			pagination: true,
			sidebar: [
				{
					label: 'Start here',
					items: [
						{ label: 'What quarry is', slug: 'index' },
						{ label: 'How it works', slug: 'concepts/how-it-works' },
						{ label: 'Box and inside', slug: 'concepts/box-and-inside' },
						{ label: 'Your first guests', slug: 'start/first-guests' },
						{ label: 'A deploy, traced', slug: 'concepts/deploy-trace' },
					],
				},
				{
					label: 'Guides',
					items: [
						'guides/new-lxc',
						'guides/new-vm',
						'guides/update-the-inside',
						'guides/disks-and-filesystems',
						'guides/vm-disks',
						'guides/vm-root-file-system',
						'guides/non-nixos-vm',
						'guides/nested',
						'guides/storage-moves-ha',
						'guides/networks',
						'guides/firewall',
						'guides/access',
						'guides/backups',
						'guides/node-settings',
						'guides/adopt-a-guest',
						'guides/retire-a-guest',
					],
				},
				{
					label: 'Reference',
					items: [
						{ label: 'Options', slug: 'reference/options' },
						{ label: 'Commands', slug: 'reference/commands' },
						{ label: 'Checks and guards', slug: 'reference/checks' },
						{ label: 'Design rules', slug: 'reference/design-rules' },
						{ label: 'Known issues', slug: 'reference/known-issues' },
						{
							label: 'Decisions',
							collapsed: true,
							items: [{ autogenerate: { directory: 'reference/decisions' } }],
						},
					],
				},
			],
		}),
	],
});
