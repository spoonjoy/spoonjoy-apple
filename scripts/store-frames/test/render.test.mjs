import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { test } from "node:test";
import * as zlib from "node:zlib";
import { fileURLToPath } from "node:url";
import { decode, encodeOpaque } from "../png.mjs";
import { frameHtml, loadSpec, posterHtml, scenesFor, sha256, validateSpec } from "../render.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, "../../..");
const SPEC = join(ROOT, "distribution/app-store/frames/spec.json");

function solid(width, height, rgba) {
  const pixels = Buffer.alloc(width * height * 4);
  for (let i = 0; i < width * height; i += 1) pixels.set(rgba, i * 4);
  return { width, height, channels: 4, pixels };
}

/** An RGBA PNG that keeps its clear pixels, as a photographed Mac window does. */
function encodeClear({ width, height, pixels }) {
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type, "ascii"), data]);
    const ends = Buffer.alloc(8);
    ends.writeUInt32BE(data.length, 0);
    ends.writeUInt32BE(zlib.crc32(body), 4);
    return Buffer.concat([ends.subarray(0, 4), body, ends.subarray(4)]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header.set([8, 6, 0, 0, 0], 8);
  const lines = Array.from({ length: height }, (_, y) => Buffer.concat([Buffer.from([0]), pixels.subarray(y * width * 4, (y + 1) * width * 4)]));
  return Buffer.concat([encodeOpaque(solid(1, 1, [0, 0, 0, 255])).subarray(0, 8), chunk("IHDR", header), chunk("IDAT", zlib.deflateSync(Buffer.concat(lines))), chunk("IEND", Buffer.alloc(0))]);
}

test("an opaque RGBA image comes back as RGB with the same pixels", () => {
  const png = encodeOpaque(solid(5, 3, [162, 74, 56, 255]));
  const back = decode(png);
  assert.deepEqual([back.width, back.height, back.channels], [5, 3, 3]);
  assert.deepEqual([...back.pixels.subarray(0, 3)], [162, 74, 56]);
  assert.equal(png[25], 2, "colour type 2 is RGB, no alpha");
  assert.equal(sha256(png), sha256(encodeOpaque(decode(png))), "re-encoding is stable");
});

test("a pixel that is not opaque fails instead of being flattened", () => {
  assert.throws(() => encodeOpaque(solid(2, 2, [0, 0, 0, 128])), /not opaque/);
});

test("the checked-in spec is valid and matches the App Store sizes in listing.json", () => {
  const spec = loadSpec(SPEC);
  assert.deepEqual(validateSpec(spec), []);
  const listing = JSON.parse(readFileSync(join(ROOT, "distribution/app-store/listing.json"), "utf8"));
  for (const [name, set] of Object.entries(spec.sets)) {
    const sizes = (listing.screenshots[name] ?? listing.mac.screenshots[name])?.sizes ?? [];
    assert.ok(sizes.some(([w, h]) => w === set.size[0] && h === set.size[1]), `${name} ${set.size} is an App Store size`);
    assert.ok(set.shots.slice(0, 3).every((shot) => !shot.scene.endsWith("-dark")), `${name} leads with light scenes`);
  }
  assert.ok(scenesFor(spec.sets["iphone-69"]).includes("cook-mode-dark"), "one Dark Mode shot");
  assert.equal(spec.sets["iphone-61"].shots, spec.sets["iphone-69"].shots);
});

test("the spec refuses bad shots", () => {
  const spec = { palettes: { a: ["#000", "#000", "#fff", "#eee"] },
    sets: { x: { size: [1, 2], device: "watch", shots: [{ id: "cook", scene: "Cook", palette: "b" }, { id: "cook", scene: "x", palette: "a", headline: "h" }] } } };
  spec.sets.y = { size: [1, 2], device: "iphone", keep: ["05-duo.png", "duo.png"], shots: [{ id: "05-cook", scene: "x", palette: "a", headline: "h" }] };
  const errors = validateSpec(spec).join("\n");
  assert.match(errors, /keep duo.png looks like 05-duo.png/);
  assert.match(errors, /y: shot id 05-cook is used twice, or shares its number/);
  for (const what of ["device is iphone, ipad, duo or mac", "looks like 01-cook", "used twice", "no palette b", "no headline", "names a Store scene"]) {
    assert.match(errors, new RegExp(what));
  }
});

test("a set never shows one scene or one headline twice, and Duo shots name a pose", () => {
  const spec = { palettes: { a: ["#000", "#000", "#fff", "#eee"] }, sets: {
    duo: { size: [2007, 2853], device: "duo", scenes_from: "distribution/app-store/frames/scenes/iphone-duo", shots: [
      { id: "01-open", scene: "recipe-open-wide", pose: "open-wide", palette: "a", headline: "Opens like\na cookbook" },
      { id: "02-again", scene: "recipe-open-wide", pose: "open-wide", palette: "a", headline: "Opens like\na cookbook" },
      { id: "03-fold", scene: "cook-half-open", pose: "folded", palette: "a", headline: "Stand it up", siri: "Next step" }] } } };
  const errors = validateSpec(spec).join("\n");
  assert.match(errors, /duo: scene recipe-open-wide is in two shots/);
  assert.match(errors, /duo: headline "Opens like\na cookbook" is on two shots/);
  assert.match(errors, /duo\/03-fold: pose is one of closed, open-wide, open-tall, half-open/);
  assert.match(errors, /duo\/03-fold: siri is a phrase that names Spoonjoy/);
});

test("the checked-in spec takes no scene twice in any set", () => {
  const spec = loadSpec(SPEC);
  for (const [name, set] of Object.entries(spec.sets)) assert.equal(new Set(scenesFor(set)).size, set.shots.length, name);
});

test("captions are escaped and loaded from the app's own fonts", () => {
  const spec = loadSpec(SPEC);
  const html = frameHtml(spec.sets["iphone-69"], { headline: "A <b>\nB", subline: "x & y", palette: "tomato" }, spec.palettes, "/tmp/s.png");
  assert.match(html, /A &lt;b&gt;<br>B/);
  assert.match(html, /x &amp; y/);
  assert.match(html, /Apps\/Spoonjoy\/Shared\/Fonts\/Fraunces/);
  assert.doesNotMatch(html, /https?:\/\//, "nothing loads from the network");
});

test("rendering the same scenes twice gives the same bytes, at the exact size, without alpha", { timeout: 120000 }, () => {
  const dir = mkdtempSync(join(tmpdir(), "store-frames-"));
  const spec = {
    palettes: { tomato: ["#A24A38", "#7E3628", "#FBFAF4", "#F3D9CF"] },
    sets: { tiny: { size: [264, 574], scene_size: [60, 130], device: "iphone",
      shots: [{ id: "01-cook", scene: "cook-mode", palette: "tomato", kicker: "Cook mode", headline: "One big step\nat a time", subline: "Say next." }] } },
  };
  writeFileSync(join(dir, "spec.json"), JSON.stringify(spec));
  mkdirSync(join(dir, "scenes/tiny"), { recursive: true });
  writeFileSync(join(dir, "scenes/tiny/cook-mode.png"), encodeOpaque(solid(60, 130, [251, 250, 244, 255])));
  const out = execFileSync(process.execPath, [join(HERE, "../render.mjs"), "--spec", join(dir, "spec.json"), "--scenes", join(dir, "scenes"), "--out", join(dir, "out"), "--check"], { encoding: "utf8" });
  assert.match(out, /rendered twice, byte for byte the same/);
  const frame = decode(readFileSync(join(dir, "out/tiny/01-cook.png")));
  assert.deepEqual([frame.width, frame.height, frame.channels], [264, 574, 3]);
  const manifest = JSON.parse(readFileSync(join(dir, "out/manifest.json"), "utf8"));
  assert.equal(manifest.frames["tiny/01-cook.png"], sha256(readFileSync(join(dir, "out/tiny/01-cook.png"))));
  assert.ok(manifest.scenes["tiny/cook-mode.png"]);
});

// The sideways iPad runs off the bottom edge, so the bottom of its screen never shows. On 2026-12-15 that hid the cook
// and their note from "See who cooked it"; a shot with whole_screen shows the iPad whole instead.
test("a sideways iPad shot with whole_screen shows the bottom of the screen", { timeout: 120000 }, () => {
  const dir = mkdtempSync(join(tmpdir(), "store-frames-"));
  const shot = (id, scene, extra = {}) => ({ id, scene, palette: "tomato", kicker: "Cooks", headline: id, subline: "x", ...extra });
  const spec = {
    palettes: { tomato: ["#A24A38", "#7E3628", "#FBFAF4", "#F3D9CF"] },
    sets: { pad: { size: [400, 300], scene_size: [400, 300], device: "ipad", orientation: "landscape",
      shots: [shot("01-cropped", "cook-mode"), shot("02-whole", "recipe-cooks", { whole_screen: true })] } },
  };
  writeFileSync(join(dir, "spec.json"), JSON.stringify(spec));
  mkdirSync(join(dir, "scenes/pad"), { recursive: true });
  const scene = solid(400, 300, [251, 250, 244, 255]);
  for (let i = 400 * 280; i < 400 * 300; i += 1) scene.pixels.set([0, 0, 255, 255], i * 4);
  for (const name of ["cook-mode", "recipe-cooks"]) writeFileSync(join(dir, `scenes/pad/${name}.png`), encodeOpaque(scene));
  execFileSync(process.execPath, [join(HERE, "../render.mjs"), "--spec", join(dir, "spec.json"), "--scenes", join(dir, "scenes"), "--out", join(dir, "out")], { encoding: "utf8" });
  const blue = (file) => {
    const { pixels } = decode(readFileSync(join(dir, "out/pad", file)));
    let count = 0;
    for (let i = 0; i < pixels.length; i += 3) if (pixels[i + 2] > 200 && pixels[i] < 60 && pixels[i + 1] < 60) count += 1;
    return count;
  };
  assert.equal(blue("01-cropped.png"), 0, "the usual sideways frame hides the bottom of the screen");
  assert.ok(blue("02-whole.png") > 100, "whole_screen shows it");
  assert.deepEqual(validateSpec({ palettes: spec.palettes, sets: { phone: { ...spec.sets.pad, device: "iphone", orientation: undefined } } }),
    ["phone/02-whole: whole_screen is for a sideways iPad shot"]);
});

// A Mac photograph is a window with clear corners: a bezel would box it in, and a black corner would show round it.
test("a Mac window sits on the palette with no bezel, and its clear corners stay clear", { timeout: 60000 }, () => {
  const dir = mkdtempSync(join(tmpdir(), "store-frames-"));
  const spec = { palettes: { green: ["#00FF00", "#00FF00", "#FBFAF4", "#F3D9CF"] },
    sets: { mac: { size: [480, 300], device: "mac", shots: [{ id: "01-cook", scene: "cook-mode", palette: "green", headline: "h" }] } } };
  writeFileSync(join(dir, "spec.json"), JSON.stringify(spec));
  mkdirSync(join(dir, "scenes/mac"), { recursive: true });
  const html = frameHtml(spec.sets.mac, spec.sets.mac.shots[0], spec.palettes, "/tmp/s.png");
  assert.doesNotMatch(html, /#0d0c0b|class="island"/, "no bezel and no island");
  const scene = solid(480, 300, [0, 0, 255, 255]);
  for (let y = 0; y < 40; y += 1) for (let x = 0; x < 40; x += 1) scene.pixels.set([0, 0, 0, 0], (y * 480 + x) * 4);
  writeFileSync(join(dir, "scenes/mac/cook-mode.png"), encodeClear(scene));
  execFileSync(process.execPath, [join(HERE, "../render.mjs"), "--spec", join(dir, "spec.json"), "--scenes", join(dir, "scenes"), "--out", join(dir, "out")], { encoding: "utf8" });
  const { pixels, width, height } = decode(readFileSync(join(dir, "out/mac/01-cook.png")));
  const at = (x, y) => [...pixels.subarray((y * width + x) * 3, (y * width + x) * 3 + 3)];
  const row = height - 1;
  assert.deepEqual(at(width / 2, row), [0, 0, 255], "the window runs off the bottom");
  assert.deepEqual([at(47, row)[2], at(49, row)[2]], [0, 255], "the window's edge touches the palette");
  const [red, green, blue] = at(52, 94);
  assert.ok(red === 0 && blue === 0 && green > 120, `the palette shows through the clear corner: ${[red, green, blue]}`);
});

test("a scene taken on the wrong device is refused", { timeout: 60000 }, () => {
  const dir = mkdtempSync(join(tmpdir(), "store-frames-"));
  mkdirSync(join(dir, "scenes/iphone-69"), { recursive: true });
  writeFileSync(join(dir, "scenes/iphone-69/cook-mode.png"), encodeOpaque(solid(10, 10, [0, 0, 0, 255])));
  assert.throws(() => execFileSync(process.execPath, [join(HERE, "../render.mjs"), "--scenes", join(dir, "scenes"), "--out", join(dir, "out"), "--sets", "iphone-69"], { encoding: "utf8", stdio: "pipe" }),
    (error) => /is 10x10; iphone-69 scenes are 1320x2868/.test(error.stderr));
});

test("the header and search art use Apple's sizes and scenes the source set takes", () => {
  const spec = loadSpec(SPEC);
  assert.deepEqual(spec.creative.posters.map((p) => p.id), ["header", "search"]);
  const broken = structuredClone(spec);
  broken.creative.posters[0].size = [4000, 2000];
  broken.creative.posters[0].headline = "Hi";
  broken.creative.posters[1].scenes = ["cook-mode", "settings"];
  const errors = validateSpec(broken).join("\n");
  assert.match(errors, /creative\/header: size is one of 5244x2950, 3840x1646/);
  assert.match(errors, /creative\/header: no caption/);
  assert.match(errors, /iphone-69 takes no scene settings/);
});

test("a poster without a caption puts the phones in the middle; with one, beside it", () => {
  const spec = loadSpec(SPEC);
  const [header, search] = spec.creative.posters;
  const bare = posterHtml(header, spec.palettes, ["/a.png", "/b.png", "/c.png"]);
  assert.doesNotMatch(bare, /<h1>/);
  assert.equal((bare.match(/class="phone"/g) ?? []).length, 3);
  const captioned = posterHtml(search, spec.palettes, ["/a.png"]);
  assert.ok(captioned.includes(`<h1>${search.headline.replace(/\n/g, "<br>")}</h1>`), "the caption is the spec's headline");
  const left = Number(captioned.match(/class="phone" style="left:([\d.]+)px/)[1]);
  assert.ok(left > search.size[0] * 0.42, "the phone stays right of the caption");
});

test("the scene key changes with the screens, not with captions or version numbers", async () => {
  const { sceneKey } = await import("../scene-key.mjs");
  const repo = mkdtempSync(join(tmpdir(), "scene-key-"));
  const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" });
  const write = (path, text) => {
    mkdirSync(dirname(join(repo, path)), { recursive: true });
    writeFileSync(join(repo, path), text);
  };
  const commit = () => {
    git("add", "-A");
    git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "c", "--allow-empty");
    return sceneKey("HEAD", repo);
  };
  git("init", "-q");
  write("distribution/app-store/frames/spec.json", readFileSync(SPEC, "utf8"));
  write("Spoonjoy.xcodeproj/project.pbxproj", "\t\t\t\tMARKETING_VERSION = 1.2;\n\t\t\t\tCURRENT_PROJECT_VERSION = 32;\n\t\t\t\tSWIFT_VERSION = 6.0;\n");
  write("Apps/Spoonjoy/Shared/View.swift", "struct A {}\n");
  const first = commit();
  assert.match(first, /^store-scenes-[0-9a-f]{20}$/);
  write("distribution/app-store/frames/spec.json", readFileSync(SPEC, "utf8").replace("One big step", "One huge step"));
  write("Spoonjoy.xcodeproj/project.pbxproj", "\t\t\t\tMARKETING_VERSION = 1.3;\n\t\t\t\tCURRENT_PROJECT_VERSION = 40;\n\t\t\t\tSWIFT_VERSION = 6.0;\n");
  assert.equal(commit(), first, "captions and version bumps keep the key");
  write("Apps/Spoonjoy/Shared/View.swift", "struct B {}\n");
  const screens = commit();
  assert.notEqual(screens, first, "a screen change makes a new key");
  write("Spoonjoy.xcodeproj/project.pbxproj", "\t\t\t\tMARKETING_VERSION = 1.3;\n\t\t\t\tCURRENT_PROJECT_VERSION = 40;\n\t\t\t\tSWIFT_VERSION = 6.1;\n");
  assert.notEqual(commit(), screens, "a build setting change makes a new key");
  write(".github/workflows/store-scenes.yml", "status bar 10:41\n");
  assert.notEqual(commit(), screens, "a change to how scenes are taken makes a new key");
});

test("a truncated PNG fails instead of decoding as black", () => {
  const png = encodeOpaque(solid(40, 40, [10, 20, 30, 255]));
  const idat = png.indexOf("IDAT");
  const length = png.readUInt32BE(idat - 4);
  const { deflateSync, inflateSync } = zlib;
  const short = deflateSync(inflateSync(png.subarray(idat + 4, idat + 4 + length)).subarray(0, 100));
  const head = Buffer.from(png.subarray(0, idat - 4));
  const chunk = Buffer.alloc(12 + short.length);
  chunk.writeUInt32BE(short.length, 0);
  chunk.write("IDAT", 4, "ascii");
  short.copy(chunk, 8);
  assert.throws(() => decode(Buffer.concat([head, chunk])), /PNG data is 100 bytes/);
});
