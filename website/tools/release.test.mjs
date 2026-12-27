import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fallback, parseRelease } from './release.mjs';

const root = 'https://github.com/wondersus/PluginShelf/releases';

function fixture(version = '1.6.1') {
  const tag = `v${version}`;
  const asset = (name, size) => ({
    name, size, state: 'uploaded', browser_download_url: `${root}/download/${tag}/${name}`,
  });
  return {
    draft: false, prerelease: false, tag_name: tag, html_url: `${root}/tag/${tag}`,
    assets: [
      asset(`PluginShelf-${version}-universal.zip`, 3360604),
      asset(`PluginShelf-${version}-universal.pkg`, 2422763),
      asset('SHA256SUMS.txt', 196),
    ],
  };
}

test('静态回退与构建 50 的发行文件完全对应', () => {
  assert.deepEqual(parseRelease(fixture()), fallback);
  assert.equal(fallback.version, '1.6.1');
  assert.equal(fallback.tag, 'v1.6.1');
  assert.equal(fallback.pkg.size, 2422763);
  assert.equal(fallback.zip.size, 3360604);
});

test('新正式版的三个文件按名称匹配，更新版本、链接与字节数', () => {
  const data = fixture('1.10.0');
  data.assets[1].size = 2500000;
  data.assets.reverse();
  assert.deepEqual(parseRelease(data), {
    version: '1.10.0', tag: 'v1.10.0',
    pkg: { href: data.assets[1].browser_download_url, size: 2500000 },
    zip: { href: data.assets[2].browser_download_url, size: 3360604 },
    sums: data.assets[0].browser_download_url, url: data.html_url,
  });
});

test('拒绝非正式版、错误标签、非目标仓库与不完整的响应', () => {
  for (const value of [null, undefined, {}, [], 'error']) assert.equal(parseRelease(value), null);
  for (const patch of [
    { draft: true }, { prerelease: true }, { draft: 'false' }, { prerelease: undefined },
    { tag_name: 161 }, { tag_name: '1.6.1' }, { html_url: 'https://example.org/' },
    { assets: null }, { assets: [] }, { assets: [null, null, null] },
  ]) assert.equal(parseRelease({ ...fixture(), ...patch }), null);
  for (const version of ['1.6', '1.06.1', '1.6.1-beta', '1.6.1/foo', '1.6.1\n']) {
    assert.equal(parseRelease(fixture(version)), null);
  }
});

test('拒绝缺件、重名、外链、跨版本文件与无效的资源大小', () => {
  for (const index of [0, 1, 2]) {
    const data = fixture();
    const file = data.assets[index];
    const href = file.browser_download_url;
    for (const patch of [
      { state: 'new' }, { name: [file.name] }, { name: 'other.zip' },
      { browser_download_url: href.replace('github.com', 'github.com.example.org') },
      { browser_download_url: href + '?redirect' },
      ...[0, -1, 1.1, '4', null, Number.MAX_SAFE_INTEGER + 1].map(size => ({ size })),
    ]) {
      data.assets[index] = { ...file, ...patch };
      assert.equal(parseRelease(data), null);
    }
    data.assets[index] = fixture('1.6.0').assets[index];
    assert.equal(parseRelease(data), null);
    data.assets[index] = data.assets[(index + 1) % 3];
    assert.equal(parseRelease(data), null);
    data.assets.splice(index, 1);
    assert.equal(parseRelease(data), null);
  }
});
