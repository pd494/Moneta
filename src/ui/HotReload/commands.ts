/** Splits a line the way the shell does, for the quoting xcodebuild uses in its logs. */
export function words(line: string): string[] {
  const found: string[] = [];
  for (const [word] of line.matchAll(/(?:\\.|"(?:\\.|[^"\\])*"|'[^']*'|[^\s\\"'])+/g)) {
    found.push(word.replace(/\\(.)|"((?:\\.|[^"\\])*)"|'([^']*)'/g, (_, escaped, double, single) => escaped ?? double?.replace(/\\(.)/g, "$1") ?? single));
  }
  return found;
}

/** Finds a compile command for each module in an unzipped .xcactivitylog. */
export function frontendCommands(log: string): Record<string, string[]> {
  const commands: Record<string, string[]> = {};
  for (const line of log.split(/[\r\n]+/)) {
    const start = line.search(/\/(?:\\.|[^\s\\"])*\/swift-frontend -frontend -c /);
    if (start < 0) continue;
    const command = words(line.slice(start));
    const name = command[command.indexOf("-module-name") + 1];
    if (name) commands[name] = command;
  }
  return commands;
}

/** Options whose value is a file the full build owns. */
const OUTPUTS = /^(-o|-(primary-|output-)?filelist|-supplementary-output-file-map|-serialize-diagnostics-path|-index-(store|unit-output)-path|-index-unit-output-path|-pch-output-dir|-emit-.*-path|-const-gather-protocols-file)$/;
const FLAGS = /^(-frontend-parseable-output|-parseable-output|-index-.*|-emit-(dependencies|reference-dependencies|module|const-values)|-g|-gline-tables-only|-debug-info-.*|-serialize-debugging-options|-no-serialize-debugging-options)$/;

/** Turns a module's compile command into one that compiles only `file`. */
export function recompileArgs(command: string[], { file, object, list, sources, root }: { file: string; object: string; list: string; sources: string[]; root: string }) {
  const [compiler, ...rest] = command;
  const args: string[] = [];
  const generated: string[] = [];
  for (let i = 0; i < rest.length; i++) {
    const arg = rest[i]!;
    if (OUTPUTS.test(arg)) i++;
    else if (arg === "-primary-file") {
      const path = rest[++i]!;
      if (!path.startsWith(`${root}/`)) generated.push(path);
    } else if (FLAGS.test(arg)) continue;
    // A value such as -Xcc's may also end in .swift, but no compiler option here takes one.
    else if (arg.startsWith("/") && arg.endsWith(".swift")) {
      if (!arg.startsWith(`${root}/`)) generated.push(arg);
    } else args.push(arg);
  }
  return { compiler: compiler!, args: [...args, "-filelist", list, "-primary-file", file, "-o", object], sources: [...sources, ...generated] };
}
