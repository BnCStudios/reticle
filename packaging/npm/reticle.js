#!/usr/bin/env node
// Runs the program reticle with the arguments it gets. The first time it downloads the archive of its own
// version and compares it with SHA256SUMS, which came with this package. Nothing runs at installation.
"use strict";
const { spawn } = require("node:child_process");
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { gunzipSync } = require("node:zlib");
const { version } = require("./package.json");

const MAX_ARCHIVE = 256 << 20;
const MAX_UNPACKED = 1 << 30;
const file = process.platform === "win32" ? "reticle.exe" : "reticle";

function target() {
  const cpu = { x64: "x86_64", arm64: "aarch64" }[process.arch];
  const system = { linux: "linux", darwin: "macos", win32: "windows" }[process.platform];
  if (!cpu || !system) throw new Error(`there is no program for ${process.arch} ${process.platform}; it has to be built from source`);
  return `${cpu}-${system}`;
}

function wantedSum(archive) {
  let text;
  try {
    text = fs.readFileSync(path.join(__dirname, "SHA256SUMS"), "utf8");
  } catch {
    throw new Error("this package has no SHA256SUMS, so it does not come from a release");
  }
  for (const line of text.split("\n")) {
    const [sum, name] = line.trim().split(/\s+/);
    if (name === archive && /^[0-9a-f]{64}$/.test(sum)) return sum;
  }
  throw new Error(`SHA256SUMS does not name ${archive}`);
}

function cacheFolder() {
  const home = os.homedir();
  if (process.platform === "win32") return path.join(process.env.LOCALAPPDATA || path.join(home, "AppData", "Local"), "reticle", "npx");
  if (process.platform === "darwin") return path.join(home, "Library", "Caches", "reticle", "npx");
  const given = process.env.XDG_CACHE_HOME;
  return path.join(given && path.isAbsolute(given) ? given : path.join(home, ".cache"), "reticle", "npx");
}

async function download(url) {
  let answer;
  try {
    answer = await fetch(url, { signal: AbortSignal.timeout(600_000) });
  } catch (error) {
    throw new Error(`cannot download ${url}: ${error.cause?.message ?? error.message}`);
  }
  if (answer.status === 404) {
    throw new Error(`there is no ${url} (404)\nEither there is no such release, or the repository is private, which GitHub answers in the same way.`);
  }
  if (!answer.ok) throw new Error(`the server answered ${answer.status} for ${url}`);
  const parts = [];
  let size = 0;
  for await (const part of answer.body) {
    size += part.length;
    if (size > MAX_ARCHIVE) throw new Error(`${url} is too large`);
    parts.push(part);
  }
  return Buffer.concat(parts);
}

/** The content of the regular file `name` in a tar archive. */
function unpack(tar, name) {
  for (let at = 0; at + 512 <= tar.length; ) {
    const text = (start, length) => tar.toString("latin1", at + start, at + start + length).replace(/\0.*$/s, "");
    const size = parseInt(text(124, 12).trim() || "0", 8);
    if (!(size >= 0) || at + 512 + size > tar.length) break;
    if (text(0, 100) === name && (text(156, 1) || "0") === "0") return tar.subarray(at + 512, at + 512 + size);
    at += 512 + Math.ceil(size / 512) * 512;
  }
  throw new Error("the archive holds no program");
}

/** The folder with the archives. */
function source() {
  const given = process.env.RETICLE_DOWNLOAD_URL;
  if (!given) return `https://github.com/William-BnCRocks/reticle/releases/download/v${version}`;
  if (!/^(https:\/\/|http:\/\/(127\.0\.0\.1|localhost)[:/])/.test(given)) throw new Error(`RETICLE_DOWNLOAD_URL needs an https address: ${given}`);
  if (/^https?:\/\/[^/?#\\]*@/.test(given)) throw new Error(`RETICLE_DOWNLOAD_URL must not have a user name: ${given}`);
  return given.replace(/\/+$/, "");
}

async function program() {
  const archive = `reticle-${version}-${target()}.tar.gz`;
  const wanted = wantedSum(archive);
  // Its name has the sum, so another build is never taken for this one.
  const folder = path.join(cacheFolder(), `${version}-${wanted.slice(0, 16)}`);
  const place = path.join(folder, file);
  if (fs.existsSync(place)) return place;

  const base = source();
  process.stderr.write(`reticle: downloading ${archive}\n`);
  const bytes = await download(`${base}/${archive}`);
  const found = createHash("sha256").update(bytes).digest("hex");
  if (found !== wanted) throw new Error(`the SHA-256 of ${archive} is wrong; nothing was run\nwanted: ${wanted}\nfound:  ${found}`);
  const content = unpack(gunzipSync(bytes, { maxOutputLength: MAX_UNPACKED }), file);

  fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
  const temp = fs.mkdtempSync(path.join(folder, ".new-"));
  try {
    const own = path.join(temp, file);
    fs.writeFileSync(own, content, { mode: 0o755 });
    try {
      fs.renameSync(own, place);
    } catch (error) {
      // Another process may have been faster, and on Windows its program is in use.
      if (!fs.existsSync(place)) throw error;
    }
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
  return place;
}

program().then(
  (place) => {
    const child = spawn(place, process.argv.slice(2), { stdio: "inherit" });
    const signals = ["SIGINT", "SIGTERM", "SIGHUP"];
    const pass = (signal) => child.kill(signal);
    for (const signal of signals) process.on(signal, pass);
    child.on("error", (error) => {
      console.error(`reticle: cannot start ${place}: ${error.message}`);
      process.exitCode = 1;
    });
    child.on("exit", (code, signal) => {
      for (const name of signals) process.off(name, pass);
      if (signal) process.kill(process.pid, signal);
      else process.exitCode = code;
    });
  },
  (error) => {
    console.error(`reticle: ${error.message}`);
    process.exitCode = 1;
  },
);
