import assert from 'node:assert/strict';
import { test } from 'node:test';
import { page } from '../src/page.mjs';
import { downloads, files, manifestSHA256 } from './release.mjs';

test('静态 HTML 的四个入口只下载本站同一版本的三个文件', () => {
  const html = page(downloads, '');
  const dir = `./downloads/v${downloads.version}/`;
  const name = `PluginShelf-${downloads.version}-universal`;
  const dmg = dir + name + '.dmg';
  assert.deepEqual(files, [dmg, dir + name + '.pkg', dir + 'SHA256SUMS.txt']);
  const links = [...html.matchAll(/href="([^"]+)" download data-asset=/g)];
  const version = '?v=' + manifestSHA256.slice(0, 12);
  assert.deepEqual(links.map(match => match[1]), [dmg + version, dmg + version, files[1], files[2] + version]);
  assert.doesNotMatch(html, /\bzip\b|folder_zip/i);
  assert.match(html, /打开 DMG，将 PluginShelf 拖入「应用程序」/);
  assert.doesNotMatch(html, /api\.github\.com|\/releases\b/i);
});

test('结构化信息中的下载地址随站点根目录或部署子路径变化', () => {
  for (const origin of ['', 'https://example.org/', 'https://example.org/PluginShelf/']) {
    const html = page(downloads, origin);
    const schema = JSON.parse(html.match(/<script type="application\/ld\+json">(.+?)<\/script>/)[1]);
    assert.equal(schema.softwareVersion, downloads.version);
    assert.equal(schema.downloadUrl, origin ? origin + downloads.dmg.href.slice(2) : downloads.dmg.href);
  }
});
