import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { sceneKey } from "../scene-key.mjs";

const HERE = resolve(dirname(fileURLToPath(import.meta.url)), "..");

// A small repository with a made-up renderer that "frames" a scene by adding its caption, and a made-up gh, npm and npx.
function setup() {
  const tmp = mkdtempSync(join(realpathSync(tmpdir()), "release-pictures-test-"));
  const repo = join(tmp, "repo");
  const write = (path, text) => { mkdirSync(dirname(join(repo, path)), { recursive: true }); writeFileSync(join(repo, path), text); };
  const git = (...args) => execFileSync("git", ["-C", repo, "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "gc.auto=0", ...args], { encoding: "utf8" }).trim();
  const commit = (message) => { git("add", "-A"); git("commit", "-qm", message); return git("rev-parse", "HEAD"); };
  mkdirSync(repo);
  git("init", "-q", "-b", "main");
  for (const file of ["release-pictures.mjs", "scene-key.mjs", "png.mjs"]) { mkdirSync(join(repo, "scripts/store-frames"), { recursive: true }); cpSync(join(HERE, file), join(repo, "scripts/store-frames", file)); }
  const real = readFileSync(join(HERE, "render.mjs"), "utf8");
  write("scripts/store-frames/render.mjs", `${real.slice(0, real.indexOf("async function main()"))}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const at = (name) => process.argv[process.argv.indexOf(name) + 1];
  const spec = loadSpec(join(ROOT, "distribution/app-store/frames/spec.json"));
  for (const set of at("--sets").split(",")) for (const shot of spec.sets[set].shots) {
    mkdirSync(join(at("--out"), set), { recursive: true });
    writeFileSync(join(at("--out"), set, shot.id + ".html"), "scratch");
    writeFileSync(join(at("--out"), set, shot.id + ".png"), readFileSync(sceneFile(at("--scenes"), set, spec.sets[set], shot.scene), "utf8") + " " + shot.headline);
  }
}
`);
  const spec = (headline, scene = "cook") => write("distribution/app-store/frames/spec.json", JSON.stringify({ sets: {
    phone: { shots: [{ id: "01-cook", scene, headline }] }, duo: { scenes_from: "distribution/app-store/frames/scenes/duo", shots: [{ id: "01-open", scene: "open", headline }] },
  } }));
  spec("First words");
  write("distribution/app-store/frames/scenes/duo/open.png", "duo scene");
  write("distribution/app-store/screenshots/mac/01-desk.png", "mac picture");
  write("Spoonjoy.xcodeproj/project.pbxproj", "project\n");
  write("Sources/SpoonjoyCore/a.swift", "// a\n");
  const bin = join(tmp, "bin");
  mkdirSync(bin);
  const state = { runs: [], artifacts: {} };
  mkdirSync(join(tmp, "scenes/phone"), { recursive: true });
  writeFileSync(join(tmp, "scenes/phone/cook.png"), "phone scene");
  execFileSync("zip", ["-qr", join(tmp, "scenes.zip"), "phone"], { cwd: join(tmp, "scenes") });
  writeFileSync(join(bin, "gh"), `#!/usr/bin/env node
const { readFileSync, writeSync } = require("node:fs");
const state = JSON.parse(readFileSync(${JSON.stringify(join(tmp, "state.json"))}));
const path = process.argv[3].replace("repos/{owner}/{repo}/actions/", "");
const run = /^runs\\/(\\d+)\\/artifacts/.exec(path);
if (path.startsWith("workflows/store-scenes.yml/runs?branch=main&event=workflow_dispatch&status=success")) console.log(JSON.stringify({ workflow_runs: state.runs }));
else if (run) console.log(JSON.stringify({ artifacts: state.artifacts[run[1]] ?? [] }));
else if (path === "artifacts/71/zip") process.stdout.write(readFileSync(${JSON.stringify(join(tmp, "scenes.zip"))}));
else { console.error("unexpected " + path); process.exit(1); }
`, { mode: 0o755 });
  for (const tool of ["npm", "npx"]) writeFileSync(join(bin, tool), `#!/bin/sh\n[ ! -e "${tmp}/offline" ]\n`, { mode: 0o755 });
  const listing = (...sets) => { const path = join(tmp, `${sets.join("-")}.json`); writeFileSync(path, JSON.stringify({ screenshots: Object.fromEntries(sets.map((set) => [set, {}])) })); return path; };
  const run = (...args) => {
    writeFileSync(join(tmp, "state.json"), JSON.stringify(state));
    return spawnSync("node", [join(repo, "scripts/store-frames/release-pictures.mjs"), ...args], { encoding: "utf8", env: { ...process.env, PATH: `${bin}:${process.env.PATH}` } });
  };
  const find = (rev, file = listing("phone", "duo")) => {
    const { status, stdout, stderr } = run("find", "--rev", rev, "--listing", file);
    assert.equal(status, 0, stderr);
    state.said = stderr;
    return Object.fromEntries(stdout.trim().split("\n").map((line) => line.split("=")));
  };
  return { tmp, repo, write, commit, git, spec, state, listing, run, find, key: (rev) => sceneKey(rev, repo) };
}

test("it takes the scenes of the commit's own key, or the newest from a commit it contains, and never a later one's", () => {
  const { write, commit, state, find, key } = setup();
  const first = commit("first");
  write("Sources/SpoonjoyCore/a.swift", "// b\n");
  const second = commit("second");
  write("Sources/SpoonjoyCore/a.swift", "// c\n");
  const third = commit("third");
  const kept = (commitId, expired = false) => [{ id: 1, name: "scenes-phone", expired: false }, { id: 71, name: key(commitId), expired }];
  state.runs = [{ id: 30, head_sha: third }, { id: 20, head_sha: second }, { id: 10, head_sha: first }];
  assert.equal(find(second).run, "", "no run kept any scenes");
  state.artifacts = { 30: kept(third), 10: kept(first) };
  assert.equal(find(second).run, "10", "older scenes serve a newer commit; a newer commit's may show what this build lacks");
  assert.match(state.said, /::warning .*The screens may have changed since/);
  state.artifacts[20] = kept(second);
  assert.equal(find(second).run, "20");
  state.artifacts[30] = kept(second);
  assert.equal(find(second).run, "30", "the same key shows the same screens, whichever commit was photographed");
  assert.equal(state.said, "");
  state.artifacts = { 20: kept(second, true), 10: kept(first) };
  assert.equal(find(second).run, "10", "expired scenes are gone");
});

test("a new caption makes new pictures from the same scenes, and nothing else changes the key", () => {
  const { tmp, write, commit, spec, state, find, run, listing, key, git } = setup();
  const first = commit("first");
  state.runs = [{ id: 10, head_sha: first }];
  state.artifacts = { 10: [{ id: 71, name: key(first), expired: false }] };
  const before = find(first);
  write("README.md", "words\n");
  assert.deepEqual(find(commit("no picture")), before, "the next run can reuse the pictures");
  spec("Second words");
  const second = commit("caption");
  const after = find(second);
  assert.equal(after.run, "10");
  assert.notEqual(after.key, before.key);

  const out = join(tmp, "out/ios");
  const made = run("make", "--rev", second, "--listing", listing("phone", "duo"), "--run", after.run, "--out", out);
  assert.equal(made.status, 0, made.stderr);
  assert.equal(readFileSync(join(out, "phone/01-cook.png"), "utf8"), "phone scene Second words");
  assert.equal(readFileSync(join(out, "duo/01-open.png"), "utf8"), "duo scene Second words");
  assert.deepEqual(readdirSync(join(out, "phone")), ["01-cook.png"], "only pictures");
  assert.equal(readFileSync(join(out, "missing.txt"), "utf8"), "");
  assert.equal(git("worktree", "list").split("\n").length, 1, "it cleans up its checkout");
  assert.deepEqual(readdirSync(join(tmp, "out")), ["ios"], "and its scratch files, which would fill the cache");
});

test("a set outside the frames spec is the checked-in pictures of that commit", () => {
  const { tmp, write, commit, run, find, state, listing } = setup();
  const first = commit("first");
  write("distribution/app-store/screenshots/mac/01-desk.png", "newer mac picture");
  commit("second");
  state.runs = "GitHub is down";
  assert.equal(find(first, listing("mac")).run, "", "the Mac's needs no photographs, so it never waits for them");
  const { status, stderr } = run("make", "--rev", first, "--listing", listing("mac"), "--run", "", "--out", join(tmp, "out/mac"));
  assert.equal(status, 0, stderr);
  assert.equal(readFileSync(join(tmp, "out/mac/mac/01-desk.png"), "utf8"), "mac picture");
});

test("a set whose scenes are missing gets no folder and is named, and a failure leaves no folder at all", () => {
  const { tmp, git, commit, spec, state, run, listing, key } = setup();
  const first = commit("first");
  state.runs = [{ id: 10, head_sha: first }];
  state.artifacts = { 10: [{ id: 71, name: key(first), expired: false }] };
  spec("New shot", "kitchen");
  const second = commit("a scene nobody photographed");
  const make = (out) => run("make", "--rev", second, "--listing", listing("phone", "duo"), "--run", "10", "--out", out);
  const out = join(tmp, "out/ios");
  assert.equal(make(out).status, 0);
  assert.deepEqual(readdirSync(out).sort(), ["duo", "missing.txt"]);
  assert.equal(readFileSync(join(out, "missing.txt"), "utf8"), "phone: kitchen\n");

  git("rm", "-q", "distribution/app-store/frames/scenes/duo/open.png");
  const lost = run("make", "--rev", commit("a checked-in scene is gone"), "--listing", listing("phone", "duo"), "--run", "10", "--out", join(tmp, "out/lost"));
  assert.notEqual(lost.status, 0, "Store scenes can't photograph a checked-in scene");
  assert.match(lost.stderr, /has no distribution\/app-store\/frames\/scenes\/duo\/open\.png\./);
  assert.equal(existsSync(join(tmp, "out/lost")), false);

  writeFileSync(join(tmp, "offline"), "");
  assert.notEqual(make(join(tmp, "out/again")).status, 0);
  assert.equal(existsSync(join(tmp, "out/again")), false);
});
