import { createHash } from 'node:crypto';
import { basename } from 'node:path';

const releases = 'https://github.com/wondersus/PluginShelf/releases';

function release(version, pkgSize, imageSize, format = 'zip') {
  const local = format === 'dmg';
  const tag = `v${version}`;
  const base = local ? `./downloads/${tag}` : `${releases}/download/${tag}`;
  const file = `${base}/PluginShelf-${version}-universal`;
  return {
    version,
    tag,
    pkg: { href: `${file}.pkg`, size: pkgSize },
    [format]: { href: `${file}.${format}`, size: imageSize },
    sums: `${base}/SHA256SUMS.txt`,
    url: local ? `https://github.com/wondersus/PluginShelf/blob/${tag}/CHANGELOG.md` : `${releases}/tag/${tag}`,
  };
}

const packages = release('2.0.0', 2583989, 3658117, 'dmg');
export const manifestSHA256 = 'db45506f252915c6fbbf6d66e4362907b55bcc9e5fb0b9a4168500314ff0a90c';

// 保留历史发行元数据的校验接口。站点只使用 downloads。
export const fallback = release('2.0.0', 2583989, 3474230);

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

// 重制同版本镜像时刷新 URL，磁盘文件名保持不变。
export const files = [packages.dmg.href, packages.pkg.href, packages.sums];
const revision = '?v=' + manifestSHA256.slice(0, 12);
export const downloads = {
  ...packages,
  dmg: { ...packages.dmg, href: packages.dmg.href + revision },
  sums: packages.sums + revision,
};

export function verifyDownloads(dmg, pkg, sums) {
  const digest = bytes => createHash('sha256').update(bytes).digest('hex');
  if (digest(sums) !== manifestSHA256) throw Error('SHA256SUMS.txt 与正式版清单不符');
  const lines = new Set(sums.toString('utf8').trimEnd().split('\n'));
  for (const [asset, bytes] of [[packages.dmg, dmg], [packages.pkg, pkg]]) {
    const name = basename(asset.href);
    if (bytes.length !== asset.size || !lines.has(`${digest(bytes)}  ${name}`)) {
      throw Error(`${name} 的文件大小或 SHA-256 不符`);
    }
  }
}
