import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

function resolveSiteUrl() {
  if (process.env.SITE_URL) return process.env.SITE_URL;
  if (process.env.VERCEL_PROJECT_PRODUCTION_URL) {
    return `https://${process.env.VERCEL_PROJECT_PRODUCTION_URL}`;
  }
  if (process.env.CF_PAGES_URL) return process.env.CF_PAGES_URL;
  return 'https://knurl.app';
}

export default defineConfig({
  site: resolveSiteUrl(),
  integrations: [
    starlight({
      title: 'Knurl',
      description:
        'A native peripheral manager for macOS and Linux. Configure AU05 Vibe Key, Logitech MX Master 4, Elgato Key Lights, and Knurl Camera from one JSON file.',
      logo: {
        dark: './public/brand/logo-dark.svg',
        light: './public/brand/logo-light.svg',
        replacesTitle: true,
      },
      favicon: '/favicon.svg',
      social: [
        { icon: 'github', label: 'GitHub', href: 'https://github.com/nicknisi/knurl' },
      ],
      editLink: {
        baseUrl: 'https://github.com/nicknisi/knurl/edit/main/site/',
      },
      customCss: ['./src/styles/starlight.css'],
      head: [
        {
          tag: 'link',
          attrs: {
            rel: 'preconnect',
            href: 'https://fonts.googleapis.com',
          },
        },
        {
          tag: 'link',
          attrs: {
            rel: 'preconnect',
            href: 'https://fonts.gstatic.com',
            crossorigin: '',
          },
        },
        {
          tag: 'link',
          attrs: {
            rel: 'stylesheet',
            href: 'https://fonts.googleapis.com/css2?family=Atkinson+Hyperlegible+Mono:wght@400;500&family=Host+Grotesk:wght@400;500;600&display=swap',
          },
        },
      ],
      sidebar: [
        {
          label: 'Getting Started',
          items: [
            { label: 'Overview', slug: 'docs' },
            { label: 'Installation', slug: 'docs/installation' },
            { label: 'Quick Start', slug: 'docs/quick-start' },
            { label: 'Permissions & Login', slug: 'docs/permissions-and-login' },
          ],
        },
        {
          label: 'Devices & Camera',
          items: [
            { label: 'AU05 Vibe Key', slug: 'docs/devices/au05' },
            { label: 'MX Master 4', slug: 'docs/devices/mx-master-4' },
            { label: 'Elgato Key Lights', slug: 'docs/devices/key-lights' },
            { label: 'Knurl Camera & Scene Studio', slug: 'docs/camera' },
            { label: 'Native Editor (knurl-gui)', slug: 'docs/native-editor' },
          ],
        },
        {
          label: 'Reference',
          items: [
            { label: 'CLI Reference', slug: 'docs/reference/cli' },
            { label: 'Configuration Schema', slug: 'docs/reference/config' },
            { label: 'Bindings & Actions', slug: 'docs/reference/bindings' },
          ],
        },
        {
          label: 'Building & Packaging',
          items: [
            { label: 'Build from Source', slug: 'docs/building' },
            { label: 'Packaging & Releases', slug: 'docs/packaging' },
          ],
        },
      ],
    }),
  ],
});
