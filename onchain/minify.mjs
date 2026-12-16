// node minify.mjs in.html out.html: terser for the script, csso for the style, collapsed whitespace elsewhere.
import fs from 'fs';
import {minify} from 'terser';
import * as csso from 'csso';

const [inp, out] = process.argv.slice(2);
const src = fs.readFileSync(inp, 'utf8');
const css = src.match(/<style>([\s\S]*?)<\/style>/)[1], js = src.match(/<script>([\s\S]*?)<\/script>/)[1];
const t = await minify(js, {ecma: 2022, module: false, toplevel: true,
  compress: {passes: 3, unsafe: true, unsafe_arrows: true, unsafe_methods: true, pure_getters: true, toplevel: true},
  mangle: {toplevel: true}, format: {comments: false}});
const h = src.replace(css, () => csso.minify(css, {restructure: true}).css).replace(js, () => t.code);
const parts = h.split(/(<script>[\s\S]*?<\/script>|<style>[\s\S]*?<\/style>)/);
fs.writeFileSync(out, parts.map((p, i) => i % 2 ? p : p.replace(/>\s+</g, '><').replace(/\s{2,}/g, ' ')).join(''));
