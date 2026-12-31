import { createHash } from 'node:crypto';
import { basename } from 'node:path';

const releases = 'https://github.com/wondersus/PluginShelf/releases';

function release(version, pkgSize, zipSize, local = false) {
  const tag = `v${version}`;
  const base = local ? `./downloads/${tag}` : `${releases}/download/${tag}`;
  const file = `${base}/PluginShelf-${version}-universal`;
  return {
    version,
    tag,
    pkg: { href: `${file}.pkg`, size: pkgSize },
    zip: { href: `${file}.zip`, size: zipSize },
    sums: `${base}/SHA256SUMS.txt`,
    url: local ? `https://github.com/wondersus/PluginShelf/blob/${tag}/CHANGELOG.md` : `${releases}/tag/${tag}`,
  };
}

export const downloads = release('2.0.0', 2583989, 3474230, true);
export const manifestSHA256 = '7adf0879f203f9baf7da90e1b41fa56ae173b90eb2e5a800381c08262825f3f3';

// 保留历史发行元数据的校验接口。站点只使用 downloads。
export const fallback = release(downloads.version, downloads.pkg.size, downloads.zip.size);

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

export const files = [downloads.zip.href, downloads.pkg.href, downloads.sums];

export function verifyDownloads(zip, pkg, sums) {
  const digest = bytes => createHash('sha256').update(bytes).digest('hex');
  if (digest(sums) !== manifestSHA256) throw Error('SHA256SUMS.txt 与正式版清单不符');
  const lines = new Set(sums.toString('utf8').trimEnd().split('\n'));
  for (const [asset, bytes] of [[downloads.zip, zip], [downloads.pkg, pkg]]) {
    const name = basename(asset.href);
    if (bytes.length !== asset.size || !lines.has(`${digest(bytes)}  ${name}`)) {
      throw Error(`${name} 的文件大小或 SHA-256 不符`);
    }
  }
}
