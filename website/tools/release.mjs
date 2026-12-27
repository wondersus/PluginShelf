const releases = 'https://github.com/wondersus/PluginShelf/releases';

function release(version, pkgSize, zipSize) {
  const tag = `v${version}`;
  const base = `${releases}/download/${tag}`;
  const file = `${base}/PluginShelf-${version}-universal`;
  return {
    version,
    tag,
    pkg: { href: `${file}.pkg`, size: pkgSize },
    zip: { href: `${file}.zip`, size: zipSize },
    sums: `${base}/SHA256SUMS.txt`,
    url: `${releases}/tag/${tag}`,
  };
}

export const fallback = release('1.6.1', 2422763, 3360604);

export function parseRelease(value) {
  if (value?.draft !== false || value.prerelease !== false) return null;
  const { tag_name: tag, assets } = value;
  if (typeof tag !== 'string' || !/^v(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}$/.test(tag)) return null;
  if (!Array.isArray(assets) || assets.length !== 3) return null;

  const sizes = new Map();
  for (const asset of assets) {
    if (asset?.state !== 'uploaded' || typeof asset.name !== 'string') return null;
    if (!Number.isSafeInteger(asset.size) || asset.size <= 0) return null;
    const href = `${releases}/download/${tag}/${asset.name}`;
    if (asset.browser_download_url !== href) return null;
    sizes.set(href, asset.size);
  }

  const version = tag.slice(1);
  const result = release(version);
  if (value.html_url !== result.url || !sizes.has(result.sums)) return null;
  result.pkg.size = sizes.get(result.pkg.href);
  result.zip.size = sizes.get(result.zip.href);
  return result.pkg.size && result.zip.size ? result : null;
}
