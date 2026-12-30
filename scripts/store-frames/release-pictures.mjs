#!/usr/bin/env node
// Makes the App Store screenshots that go with a build, from the build's own commit, for the App Store and App Store
// preview workflows (docs/apple-distribution.md#app-store-screenshots). It decides nothing about the App Store: apple-distribution-kit
// compares the folder with Apple's pictures and uploads only a set that differs.
//
//   node scripts/store-frames/release-pictures.mjs find --rev SHA --listing FILE
//     prints run=<the Store scenes run to use, or nothing> and key=<a hash of all that goes into the pictures>
//   node scripts/store-frames/release-pictures.mjs make --rev SHA --listing FILE --run ID --out DIR
//     writes DIR/<set>/*.png for each set the listing names, and DIR/missing.txt: the sets it has no scenes for
//
// A set in the frames spec is framed from Store scenes, or from checked-in scenes where it names them (scenes_from); a
// set outside the spec is the checked-in pictures. Store scenes are the ones photographed for this commit's own scene
// key, or else the newest from a commit it contains. That is what lets a new caption go out without a Mac: photographs
// take hours, and one set of them serves many releases. The run warns when the screens may have changed since, because
// a caption must stay true of the picture under it.
// DIR appears only when all of it is made, so a failure can't look like a set that has no pictures.
//
// Runs in a whole clone, and reads GitHub through gh.
import { createHash } from "node:crypto";
import { execFileSync, spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import { sceneKey } from "./scene-key.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const INPUTS = ["scripts/store-frames", "distribution/app-store/frames", "distribution/app-store/screenshots", "Apps/Spoonjoy/Shared/Fonts"];

const run = (command, args, options = {}) => execFileSync(command, args, { maxBuffer: 1024 * 1024 * 1024, ...options });
const git = (...args) => run("git", ["-C", ROOT, ...args], { encoding: "utf8" }).trim();
const gh = (path) => JSON.parse(run("gh", ["api", `repos/{owner}/{repo}/actions/${path}`], { cwd: ROOT, encoding: "utf8" }));

/** The scenes a Store scenes run kept, or undefined. */
const scenesOf = (id) => gh(`runs/${id}/artifacts?per_page=100`).artifacts.find(({ name, expired }) => name.startsWith("store-scenes-") && !name.startsWith("store-scenes-logs-") && !expired);

function contains(rev, commit) {
  const { status, stderr } = spawnSync("git", ["-C", ROOT, "merge-base", "--is-ancestor", commit, rev], { encoding: "utf8" });
  if (status > 1 || status === null) throw new Error(`git could not compare ${commit} with ${rev}: ${stderr}`);
  return status === 0;
}

/** Only main's own Store scenes runs count: any pull request can upload an artifact with the same name. */
function findRun(rev) {
  const spec = JSON.parse(git("show", `${rev}:distribution/app-store/frames/spec.json`));
  if (!sets.some((set) => spec.sets[set] && !spec.sets[set].scenes_from)) return undefined;
  const key = sceneKey(rev, ROOT);
  let earlier;
  for (const { id, head_sha } of gh("workflows/store-scenes.yml/runs?branch=main&event=workflow_dispatch&status=success&per_page=50").workflow_runs) {
    const scenes = scenesOf(id);
    if (scenes?.name === key) return id;
    if (scenes && earlier === undefined && contains(rev, head_sha)) earlier = { id, head_sha };
  }
  if (earlier) console.error(`::warning title=Older photographs::The screens may have changed since these photographs, which show ${earlier.head_sha.slice(0, 7)} and go under ${rev.slice(0, 7)}'s captions. Run Store scenes if they no longer show the app.`);
  return earlier?.id;
}

async function make({ rev, sets, id, out }) {
  mkdirSync(dirname(out), { recursive: true });
  const work = mkdtempSync(join(dirname(out), "release-pictures-"));
  const source = join(work, "source");
  git("worktree", "add", "--quiet", "--detach", source, rev);
  try {
    const { loadSpec, scenesFor, sceneFile } = await import(pathToFileURL(join(source, "scripts/store-frames/render.mjs")).href);
    const spec = loadSpec(join(source, "distribution/app-store/frames/spec.json"));
    const scenes = join(work, "scenes");
    mkdirSync(scenes);
    if (id && sets.some((set) => spec.sets[set] && !spec.sets[set].scenes_from)) {
      const zip = join(work, "scenes.zip");
      writeFileSync(zip, run("gh", ["api", `repos/{owner}/{repo}/actions/artifacts/${scenesOf(id).id}/zip`], { cwd: ROOT }));
      run("unzip", ["-q", zip, "-d", scenes]);
    }
    const lacking = (set) => scenesFor(spec.sets[set]).filter((scene) => !existsSync(sceneFile(scenes, set, spec.sets[set], scene)));
    const framed = sets.filter((set) => spec.sets[set] && lacking(set).length === 0);
    const missing = sets.filter((set) => spec.sets[set] && lacking(set).length > 0);
    // Store scenes doesn't photograph these, so running it again wouldn't bring them back.
    const gone = missing.filter((set) => spec.sets[set].scenes_from)
      .flatMap((set) => lacking(set).map((scene) => `${spec.sets[set].scenes_from}/${scene}.png`));
    if (gone.length) throw new Error(`${rev.slice(0, 7)} has no ${gone.join(", ")}. Add it back to the repository.`);
    const frames = join(work, "frames");
    if (framed.length) {
      const renderer = join(source, "scripts/store-frames");
      // Downloaded code needs no GitHub token, and no install script of its own.
      const { GH_TOKEN: _token, ...env } = process.env;
      run("npm", ["ci", "--no-audit", "--no-fund", "--ignore-scripts"], { cwd: renderer, env, stdio: "inherit" });
      run("npx", ["playwright", "install", "chromium"], { cwd: renderer, env, stdio: "inherit" });
      run("node", [join(renderer, "render.mjs"), "--scenes", scenes, "--out", frames, "--sets", framed.join(",")], { cwd: source, env, stdio: "inherit" });
    }
    const made = join(work, "made");
    mkdirSync(made);
    for (const set of sets.filter((name) => !missing.includes(name))) {
      const from = framed.includes(set) ? join(frames, set) : join(source, "distribution/app-store/screenshots", set);
      mkdirSync(join(made, set));
      for (const file of readdirSync(from).filter((name) => name.endsWith(".png"))) copyFileSync(join(from, file), join(made, set, file));
    }
    writeFileSync(join(made, "missing.txt"), missing.map((set) => `${set}: ${lacking(set).join(", ")}\n`).join(""));
    renameSync(made, out);
  } finally {
    git("worktree", "remove", "--force", source);
    rmSync(work, { recursive: true, force: true });
  }
}

const { values, positionals: [command] } = parseArgs({
  allowPositionals: true,
  options: { rev: { type: "string" }, listing: { type: "string" }, run: { type: "string" }, out: { type: "string" } },
});
if (!["find", "make"].includes(command) || !values.rev || !values.listing) throw new Error("find or make, with --rev SHA and --listing FILE");
const sets = Object.keys(JSON.parse(readFileSync(values.listing, "utf8")).screenshots ?? {});
if (command === "find") {
  const id = findRun(values.rev) ?? "";
  const inputs = git("ls-tree", "-r", values.rev, "--", ...INPUTS);
  console.log(`run=${id}\nkey=${createHash("sha256").update(JSON.stringify([id, sets, inputs])).digest("hex").slice(0, 20)}`);
} else {
  if (!values.out) throw new Error("make needs --out DIR");
  await make({ rev: values.rev, sets, id: values.run, out: resolve(values.out) });
}
