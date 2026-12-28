import { expect, it } from "vitest";
import { frontendCommands, recompileArgs } from "../../src/ui/HotReload/commands";

const log = [
  "noise",
  '12"/Applications/Xcode\\ 27.app/usr/bin/swift-frontend -frontend -c /repo/src/ui/MonetaApp/A.swift -primary-file /repo/src/ui/MonetaApp/B.swift /derived/Generated.swift -emit-dependencies-path /derived/B.d -serialize-diagnostics-path /derived/B.dia -target arm64-apple-ios26.0 -Xcc -DNAME=\\"x\\ y\\" -g -module-name MonetaApp -o /derived/B.o',
  "swiftc -frontend",
].join("\r");

it("turns a build's command into one that compiles a single file", () => {
  const command = frontendCommands(log).MonetaApp!;
  const { compiler, args, sources } = recompileArgs(command, { file: "/repo/src/ui/MonetaApp/A.swift", object: "/out/A.o", list: "/out/list", sources: ["/repo/src/ui/MonetaApp/A.swift", "/repo/src/ui/MonetaApp/New.swift"], root: "/repo" });
  expect(compiler).toBe("/Applications/Xcode 27.app/usr/bin/swift-frontend");
  expect(args).toEqual(["-frontend", "-c", "-target", "arm64-apple-ios26.0", "-Xcc", '-DNAME="x y"', "-module-name", "MonetaApp", "-filelist", "/out/list", "-primary-file", "/repo/src/ui/MonetaApp/A.swift", "-o", "/out/A.o"]);
  expect(sources).toEqual(["/repo/src/ui/MonetaApp/A.swift", "/repo/src/ui/MonetaApp/New.swift", "/derived/Generated.swift"]);
});
