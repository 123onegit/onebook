'use strict';
/** EPUB 解析：container.xml → OPF → spine 顺序 → xhtml 提取纯文本（对齐安卓版 EpubParser） */
const AdmZip = require('adm-zip');
const path = require('path');
const { htmlToText, stripTags } = require('./textutil');

function resolvePath(dir, href) {
  let h = decodeURIComponent(String(href).split('#')[0]).replace(/\\/g, '/').replace(/^\/+/, '');
  const joined = dir ? dir.replace(/\/+$/, '') + '/' + h : h;
  return path.posix.normalize(joined);
}

function guessTitle(html, idx) {
  let m = /<h[1-3][^>]*>([\s\S]{1,120}?)<\/h[1-3]>/i.exec(html);
  if (m) {
    const t = stripTags(m[1]).trim();
    if (t) return t.slice(0, 60);
  }
  m = /<title[^>]*>([^<]{1,120})</i.exec(html);
  if (m) {
    const t = m[1].trim();
    if (t && t.toLowerCase() !== 'untitled') return t.slice(0, 60);
  }
  return `第 ${idx} 章`;
}

function xmlDecode(s) {
  return String(s || '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'");
}

/**
 * @param {string|Buffer} fileOrBuffer epub 路径或字节
 * @returns {{title:string|null, author:string|null, chapters:{href:string,title:string,text:string}[]}}
 */
function parse(fileOrBuffer) {
  const zip = Buffer.isBuffer(fileOrBuffer) ? new AdmZip(fileOrBuffer) : new AdmZip(fileOrBuffer);
  const entries = new Map();
  for (const e of zip.getEntries()) entries.set(e.entryName.replace(/\\/g, '/'), e);

  const containerEntry = entries.get('META-INF/container.xml');
  if (!containerEntry) throw new Error('无效 EPUB：缺少 container.xml');
  const container = containerEntry.getData().toString('utf8');
  const mOpf = /full-path\s*=\s*["']([^"']+)["']/.exec(container);
  if (!mOpf) throw new Error('无效 EPUB：container.xml 缺少 rootfile');
  const opfPath = mOpf[1];
  const opfDir = opfPath.includes('/') ? opfPath.slice(0, opfPath.lastIndexOf('/')) : '';
  const opfEntry = entries.get(opfPath);
  if (!opfEntry) throw new Error('无效 EPUB：找不到 OPF');
  const opf = opfEntry.getData().toString('utf8');

  const mTitle = /<dc:title[^>]*>([\s\S]*?)<\/dc:title>/i.exec(opf);
  const mAuthor = /<dc:creator[^>]*>([\s\S]*?)<\/dc:creator>/i.exec(opf);
  const title = mTitle ? xmlDecode(stripTags(mTitle[1])).trim() : null;
  const author = mAuthor ? xmlDecode(stripTags(mAuthor[1])).trim() : null;

  // manifest: id -> href（兼容属性顺序差异）
  const manifest = {};
  const itemRe = /<item\b[^>]*>/gi;
  let im;
  while ((im = itemRe.exec(opf))) {
    const tag = im[0];
    const id = /\bid\s*=\s*["']([^"']+)["']/i.exec(tag);
    const href = /\bhref\s*=\s*["']([^"']+)["']/i.exec(tag);
    if (id && href) manifest[id[1]] = xmlDecode(href[1]);
  }
  const spineIds = [];
  const refRe = /<itemref\b[^>]*\bidref\s*=\s*["']([^"']+)["']/gi;
  let rm;
  while ((rm = refRe.exec(opf))) spineIds.push(rm[1]);

  const chapters = [];
  let idx = 1;
  for (const id of spineIds) {
    const href = manifest[id];
    if (!href) continue;
    if (!/\.(x?html?|htm)$/i.test(href)) continue;
    const entry = entries.get(resolvePath(opfDir, href));
    if (!entry) continue;
    const html = entry.getData().toString('utf8');
    const text = htmlToText(html);
    if (!text.trim()) continue;
    chapters.push({ href, title: guessTitle(html, idx), text });
    idx++;
  }
  if (!chapters.length) throw new Error('EPUB 中未提取到正文');
  return { title, author, chapters };
}

module.exports = { parse };
