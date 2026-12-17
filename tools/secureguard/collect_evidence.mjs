import { spawnSync } from "node:child_process";
import fs from "node:fs";

const root = process.cwd();
const outDir = "build/secureguard";
fs.mkdirSync(outDir, { recursive: true });

const deps = process.env.SALAH_DEPS ?? "";
const deno = process.env.DENO_BIN ?? "";

function run(label, command, args, options = {}) {
  console.log(`\n== ${label}\n$ ${command} ${args.join(" ")}`);
  const result = spawnSync(command, args, {
    cwd: root,
    encoding: "utf8",
    shell: process.platform === "win32",
    maxBuffer: 64 * 1024 * 1024,
    ...options,
  });
  const output = options.stdoutOnly
    ? (result.stdout ?? "")
    : `${result.stdout ?? ""}\n${result.stderr ?? ""}`;
  fs.writeFileSync(`${outDir}/${options.file}`, output, "utf8");
  console.log(`exit=${result.status ?? "null"} -> ${outDir}/${options.file}`);
  return result.status === 0;
}

const flutterOk = run("Flutter analyze", "flutter", ["analyze", "--no-pub"], {
  file: "flutter-analyze.txt",
});
const testsOk = run("Flutter tests", "flutter", ["test", "--reporter", "json"], {
  file: "flutter-tests.json",
  stdoutOnly: true,
});

let sqlOk = false;
if (deps) {
  sqlOk = run(
    "SecureGuard database suite",
    "node",
    [
      "supabase/tests/run_local.mjs",
      "--deps",
      deps,
      "--through",
      "security",
      "--suite",
      "security_guard_rls.sql",
      "--verbose",
    ],
    { file: "sql-tests.txt" },
  );
} else {
  fs.writeFileSync(
    `${outDir}/sql-tests.txt`,
    "NOT EXECUTED: set SALAH_DEPS to an npm prefix containing embedded-postgres and pg.\n",
  );
}

let edgeOk = false;
if (deno) {
  edgeOk = run(
    "SecureGuard edge handler tests",
    deno,
    [
      "test",
      "--allow-env",
      "--allow-net",
        "supabase/functions/security-ingest/handler_test.ts",
      "supabase/functions/auth-login/handler_test.ts",
      "supabase/functions/security-detect/handler_test.ts",
      "supabase/functions/ai-diagnose/handler_test.ts",
      "supabase/functions/fraud-scan/handler_test.ts",
    ],
    { file: "edge-tests.txt" },
  );
} else {
  fs.writeFileSync(
    `${outDir}/edge-tests.txt`,
    "NOT EXECUTED: set DENO_BIN to a Deno executable.\n",
  );
}

const report = run(
  "Generate SecureGuard report",
  "node",
  ["tools/secureguard/generate_report.mjs"],
  { file: "report-generation.txt" },
);

console.log(
  `\nSummary: analyze=${flutterOk} flutter=${testsOk} sql=${sqlOk} edge=${edgeOk} report=${report}`,
);
