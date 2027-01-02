import fs from 'node:fs';
import path from 'node:path';

export const REPO = 'nicknisi/knurl';
export const REPO_URL = `https://github.com/${REPO}`;
export const RELEASES_URL = `${REPO_URL}/releases`;
export const LATEST_RELEASE_URL = `${RELEASES_URL}/latest`;
export const LATEST_API_URL = `https://api.github.com/repos/${REPO}/releases/latest`;

function readRepoVersion(): string {
  try {
    const versionFile = path.resolve(process.cwd(), '../version.txt');
    const raw = fs.readFileSync(versionFile, 'utf8').trim();
    if (/^\d+\.\d+\.\d+/.test(raw)) return raw;
  } catch {
    // Fallback if built outside the monorepo root.
  }
  return '0.12.0';
}

export const FALLBACK_VERSION = readRepoVersion();
export const FALLBACK_TAG = `v${FALLBACK_VERSION}`;

export function releaseAssetUrl(tag: string, filename: string): string {
  return `${RELEASES_URL}/download/${tag}/${filename}`;
}

export function fallbackAssets() {
  const v = FALLBACK_VERSION;
  const tag = FALLBACK_TAG;
  return {
    tag,
    version: v,
    dmg: releaseAssetUrl(tag, 'Knurl.dmg'),
    appZip: releaseAssetUrl(tag, 'Knurl.app.zip'),
    macTar: releaseAssetUrl(tag, 'knurl-darwin-arm64.tar.gz'),
    linuxX64Tar: releaseAssetUrl(tag, 'knurl-linux-x86_64.tar.gz'),
    linuxArm64Tar: releaseAssetUrl(tag, 'knurl-linux-arm64.tar.gz'),
    debAmd64: releaseAssetUrl(tag, `knurl_${v}_amd64.deb`),
    debArm64: releaseAssetUrl(tag, `knurl_${v}_arm64.deb`),
    archPkg: releaseAssetUrl(tag, `knurl-bin-${v}-1-x86_64.pkg.tar.zst`),
    sha256sums: releaseAssetUrl(tag, 'SHA256SUMS'),
  };
}
