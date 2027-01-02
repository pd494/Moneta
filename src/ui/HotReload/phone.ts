#!/usr/bin/env bun
// Keeps "Moneta Dev" on a real iPhone up to date, on any network. See the README.
import { $, Glob } from "bun";
import { createHash, createPublicKey, sign } from "node:crypto";
import { existsSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join, resolve } from "node:path";
import { frontendCommands, recompileArgs } from "./commands";

interface Config {
  /** The relay's host, without https. */
  host: string;
  macToken: string;
  phoneToken: string;
  /** The iPhone's id in `xcrun devicectl list devices`. */
  device: string;
  /** The branch whose pushes show on the phone. */
  branch: string;
}

const home = join(homedir(), "Library/Application Support/MonetaLive");
const config: Config = await Bun.file(join(home, "config.json")).json();
/** An Ed25519 key that never leaves this Mac. The app holds its public half and ignores whatever it didn't sign. */
const key = readFileSync(join(home, "key.pem"), "utf8");
const root = resolve(import.meta.dir, "../../..");
const out = join(home, "build");
const app = join(out, "Moneta Dev.app");
/** Belongs to the team, which a build for a real phone needs. */
const bundle = "dev.pd494.moneta.dev";

interface State {
  build: string;
  seq: number;
  /** The hash of every source the phone runs now. */
  running: Record<string, string>;
  /** The hash of every source at the last full build. */
  built: Record<string, string>;
  /** The last command for each module. */
  commands: Record<string, string[]>;
  /** The compiled object of every file changed since the full build. */
  objects: Record<string, string>;
  identity: string;
}

const statePath = join(out, "state.json");
let state: State | undefined = existsSync(statePath) ? await Bun.file(statePath).json() : undefined;
const save = () => Bun.write(statePath, JSON.stringify(state));

const log = (...what: unknown[]) => console.log(new Date().toISOString().slice(11, 23), ...what);
const relay = (path: string, body?: BodyInit) =>
  fetch(`https://${config.host}${path}`, { method: "POST", headers: { Authorization: `Bearer ${config.macToken}` }, body: body ?? null }).then((response) => {
    if (!response.ok) throw new Error(`The relay answered ${response.status} to ${path}`);
    return response;
  });

// MARK: Sources

const hashes = new Map<string, { stamp: string; hash: string }>();

/** Every file that ends up in the app, with a hash of what it holds. */
function sources(): Record<string, string> {
  const found: Record<string, string> = {};
  for (const folder of ["src/core", "src/ui"]) {
    for (const file of new Glob("**/*").scanSync({ cwd: join(root, folder), onlyFiles: true })) {
      if (/(^|\/)(HotReload\/|ci_scripts\/|\.build\/|xcuserdata\/|\.DS_Store)/.test(file)) continue;
      const path = join(root, folder, file);
      const { mtimeMs, size } = statSync(path);
      const stamp = `${mtimeMs} ${size}`;
      let known = hashes.get(path);
      if (known?.stamp !== stamp) {
        known = { stamp, hash: createHash("sha1").update(readFileSync(path)).digest("hex") };
        hashes.set(path, known);
      }
      found[path] = known.hash;
    }
  }
  return found;
}

const differing = (now: Record<string, string>, then: Record<string, string>) => [...new Set([...Object.keys(now), ...Object.keys(then)])].filter((path) => now[path] !== then[path]);

const moduleOf = (path: string) => (path.startsWith(join(root, "src/core/")) ? "Moneta" : path.startsWith(join(root, "src/ui/MonetaApp/")) ? "MonetaApp" : undefined);

/** Only code in the app or the core can change while the app runs. */
const reloadable = (path: string, now: Record<string, string>) => path.endsWith(".swift") && path in now && moduleOf(path) !== undefined;

// MARK: Full build

async function fullBuild(why: string): Promise<void> {
  const started = Date.now();
  log(`Building: ${why}`);
  note("Building a new version…");
  const built = sources();
  const build = crypto.randomUUID().replaceAll("-", "");
  await $`xcodebuild -quiet -scheme PhoneReload -configuration Debug -destination generic/platform=iOS -derivedDataPath ${out}/PhoneReload CODE_SIGNING_ALLOWED=NO build`.cwd(join(root, "src/ui/HotReload"));
  await $`rm -rf ${out}/App/Logs/Build ${out}/objects`;
  await $`xcodebuild -quiet -project ${root}/src/ui/Moneta.xcodeproj -scheme MonetaApp -configuration Debug -destination generic/platform=iOS -derivedDataPath ${out}/App -allowProvisioningUpdates ${"OTHER_LDFLAGS=$(inherited) -Xlinker -interposable"} EMIT_FRONTEND_COMMAND_LINES=YES DEBUG_BUNDLE_ID=${bundle} COMPILATION_CACHE_ENABLE_CACHING=NO build`;

  const commands = { ...state?.commands };
  for await (const file of new Glob("*.xcactivitylog").scan({ cwd: join(out, "App/Logs/Build"), absolute: true })) {
    Object.assign(commands, frontendCommands(await $`gunzip -c < ${file}`.text()));
  }
  for (const module of ["Moneta", "MonetaApp"]) if (!commands[module]) throw new Error(`The build log has no compile command for ${module}. Delete ${out}/App and build again.`);

  await $`rm -rf ${app} && ditto ${out}/App/Build/Products/Debug-iphoneos/MonetaApp.app ${app}`;
  await $`mkdir -p ${app}/Frameworks && ditto ${out}/PhoneReload/Build/Products/Debug-iphoneos/PackageFrameworks/PhoneReload.framework ${app}/Frameworks/PhoneReload.framework`;
  await Bun.write(join(app, "reload.json"), JSON.stringify({ host: config.host, token: config.phoneToken, key: createPublicKey(key).export({ format: "der", type: "spki" }).subarray(-32).toString("base64"), build }));
  const signature = await $`codesign -dvv ${app} 2>&1`.text();
  const identity = /^Authority=(Apple Development.*)$/m.exec(signature)?.[1];
  if (!identity) throw new Error("The app isn't signed for development.");
  await $`codesign -f -s ${identity} --timestamp=none ${app}/Frameworks/PhoneReload.framework`.quiet();
  await $`codesign -f -s ${identity} --timestamp=none --preserve-metadata=identifier,entitlements,flags --generate-entitlement-der ${app}`.quiet();

  await relay(`/build?build=${build}`);
  state = { build, seq: 0, running: built, built, commands, objects: {}, identity };
  await save();
  log(`Built in ${seconds(started)}`);
  await install();
  log(`Installed after ${seconds(started)}`);
}

const seconds = (since: number) => `${((Date.now() - since) / 1000).toFixed(1)} s`;

/** Straight onto the phone when it is near, and otherwise as a download the phone asks about. */
async function install(): Promise<void> {
  if (existsSync(join(home, "hold"))) return log(`Not installed, because ${home}/hold exists.`);
  const direct = await $`xcrun devicectl device install app --timeout 60 --device ${config.device} ${app}`.quiet().nothrow();
  if (direct.exitCode === 0) {
    await $`xcrun devicectl device process launch --terminate-existing --device ${config.device} ${bundle}`.quiet().nothrow();
    return;
  }
  log("The phone isn't reachable from here, so it gets a download.");
  await $`rm -rf ${out}/ipa && mkdir -p ${out}/ipa/Payload && ditto ${app} ${out}/ipa/Payload/MonetaApp.app`;
  await $`zip -qry ../app.ipa Payload`.cwd(join(out, "ipa"));
  await relay("/app", Bun.file(join(out, "app.ipa")));
  const manifest = `https://${config.host}/install/${state!.build}/manifest.plist?bundle=${bundle}`;
  await relay("/step", signed({ install: `itms-services://?action=download-manifest&url=${encodeURIComponent(manifest)}` }));
  await $`rm -rf ${out}/ipa ${out}/app.ipa`;
}

// MARK: Reload

const sdk = (await $`xcrun --sdk iphoneos --show-sdk-path`.text()).trim();
const clang = (await $`xcrun --sdk iphoneos -f clang`.text()).trim();

async function compile(files: string[], now: Record<string, string>): Promise<Record<string, string>> {
  const waiting = [...files];
  const objects: Record<string, string> = {};
  const failures: string[] = [];
  const work = async () => {
    for (let file = waiting.pop(); file; file = waiting.pop()) {
      const module = moduleOf(file)!;
      const object = join(out, "objects", `${now[file]}-${basename(file)}.o`);
      const list = `${object}.list`;
      const inModule = Object.keys(now).filter((path) => path.endsWith(".swift") && moduleOf(path) === module);
      const { compiler, args, sources } = recompileArgs(state!.commands[module]!, { file, object, list, sources: inModule, root });
      await Bun.write(list, sources.join("\n"));
      const run = Bun.spawn([compiler, ...args], { cwd: root, stdout: "pipe", stderr: "pipe" });
      const errors = await new Response(run.stderr).text();
      if ((await run.exited) === 0) objects[file] = object;
      else failures.push(errors);
    }
  };
  await Promise.all([work(), work(), work(), work()]);
  if (failures.length) throw new CompileError(failures.join("\n"));
  return objects;
}

class CompileError extends Error {}

/** Links and signs one library. iOS only loads it because the app's own developer certificate signed it. */
async function link(objects: string[], name: string): Promise<Uint8Array<ArrayBuffer>> {
  const dylib = join(out, "objects", name);
  const frameworks = join(out, "App/Build/Products/Debug-iphoneos");
  const swift = join(clang, "../../lib/swift/iphoneos");
  await $`${clang} -arch arm64 -dynamiclib -isysroot ${sdk} -miphoneos-version-min=26.0 -L${swift} -L${frameworks} -F${frameworks} -F${frameworks}/PackageFrameworks -undefined dynamic_lookup -Xlinker -interposable -Xlinker -S -Xlinker -w -install_name @rpath/${name} -rpath /usr/lib/swift ${objects} -o ${dylib}`.quiet();
  await $`codesign -f -s ${state!.identity} --timestamp=none ${dylib}`.quiet();
  return Bun.file(dylib).bytes();
}

type Message = { patch: { build: string; seq: number; all: boolean; files: string[] } } | { note: string } | { install: string };

/** A signature, a line that says what the message is, and any code. */
function signed(message: Message, code = new Uint8Array()): Uint8Array<ArrayBuffer> {
  const content = Buffer.concat([Buffer.from(`${JSON.stringify(message)}\n`), code]);
  return new Uint8Array(Buffer.concat([sign(null, content, key), content]));
}

let sent = 0;

async function reload(files: string[], now: Record<string, string>): Promise<void> {
  const saved = Math.max(...files.map((file) => statSync(file).mtimeMs));
  const started = Date.now();
  const objects = await compile(files, now);
  const compiled = Date.now();
  const names = files.map((file) => basename(file));
  const seq = state!.seq + 1;
  const step = await link(Object.values(objects), `step${seq}.dylib`);
  sent = Date.now();
  const { phones } = (await (await relay("/step", signed({ patch: { build: state!.build, seq, all: false, files: names } }, step))).json()) as { phones: number };
  timings.set(seq, { saved, names });
  Object.assign(state!.objects, objects);
  for (const file of files) state!.running[file] = now[file]!;
  state!.seq = seq;
  log(`Sent ${names.join(", ")} to ${phones} phone(s): compile ${compiled - started} ms, link and sign ${sent - compiled} ms, send ${Date.now() - sent} ms, ${Math.round(step.length / 1024)} KB`);
  const all = await link(Object.values(state!.objects), `all${seq}.dylib`);
  await relay(`/all?seq=${seq}`, signed({ patch: { build: state!.build, seq, all: true, files: Object.keys(state!.objects).map((file) => basename(file)) } }, all));
  await save();
}

// MARK: The phone's side of the talk

const timings = new Map<number, { saved: number; names: string[] }>();
let phones = 0;
let refused: string | undefined;
let socket: WebSocket | undefined;

const note = (text: string) => {
  if (socket?.readyState === WebSocket.OPEN) socket.send(signed({ note: text }));
};

function listen(): void {
  socket = new WebSocket(`wss://${config.host}/mac`, { headers: { Authorization: `Bearer ${config.macToken}` } } as never);
  socket.onmessage = ({ data }) => {
    if (data === "pong") return;
    const message = JSON.parse(data) as { phones?: number; seq?: number; ms?: number; failure?: string | null };
    if (message.phones !== undefined) phones = message.phones;
    if (message.seq === undefined) return;
    if (message.failure) {
      log(`The phone could not load change ${message.seq}: ${message.failure}`);
      refused = message.failure;
      return;
    }
    const timing = timings.get(message.seq);
    timings.delete(message.seq);
    if (timing) log(`On the phone: ${timing.names.join(", ")}, ${Date.now() - timing.saved} ms after the save (${message.ms} ms to load)`);
  };
  socket.onclose = () => {
    phones = 0;
    setTimeout(listen, 2000);
  };
}

// MARK: Following the branch

let head = "";
let fetched = 0;

async function pull(): Promise<void> {
  if (Date.now() - fetched < (phones > 0 ? 2000 : 30_000)) return;
  const fetch = await $`git fetch -q origin ${config.branch}`.cwd(root).quiet().nothrow();
  fetched = Date.now();
  if (fetch.exitCode !== 0) return;
  const next = (await $`git rev-parse FETCH_HEAD`.cwd(root).text()).trim();
  if (next === head) return;
  const checkout = await $`git checkout -q --detach ${next}`.cwd(root).quiet().nothrow();
  if (checkout.exitCode !== 0) {
    log(`Could not switch to ${next.slice(0, 8)}: ${checkout.stderr}`);
    return;
  }
  head = next;
  log(`Now at ${next.slice(0, 8)} of ${config.branch}`);
}

// MARK: Main loop

/** Past this many files a full build is quicker. */
const MOST = 40;
let failed = "";

async function tick(): Promise<void> {
  await pull();
  const now = sources();
  const changed = state ? differing(now, state.running) : Object.keys(now);
  const version = changed.map((path) => now[path]).join();
  if (!refused && (changed.length === 0 || version === failed)) return;
  // Tried once. The next edit tries again.
  failed = version;
  const why = refused;
  refused = undefined;
  const fixed = changed.find((path) => !reloadable(path, now));
  if (!state) await fullBuild("there is none yet");
  else if (why) await fullBuild(why);
  else if (fixed) await fullBuild(`${basename(fixed)} can't change while the app runs`);
  else if (changed.length > MOST) await fullBuild(`${changed.length} files changed`);
  else {
    try {
      await reload(changed, now);
    } catch (error) {
      if (!(error instanceof CompileError)) throw error;
      // The app was compiled against the core as it was, so a new core interface needs a full build.
      if (!differing(now, state.built).some((path) => moduleOf(path) === "Moneta")) {
        log(`Did not compile:\n${error.message.split("\n").filter((line) => line.includes("error:")).join("\n")}`);
        note("The last change didn't compile");
        return;
      }
      await fullBuild("the core changed");
    }
  }
  failed = "";
}

listen();
setInterval(() => socket?.readyState === WebSocket.OPEN && socket.send("ping"), 20_000);
log(`Following ${config.branch} in ${root}`);
while (true) {
  try {
    await tick();
  } catch (error) {
    log("Failed:", error instanceof $.ShellError ? `${error.stderr}${error.stdout}`.slice(-4000) : error);
    note("The build failed. The app stays as it is.");
    await Bun.sleep(5000);
  }
  await Bun.sleep(200);
}
