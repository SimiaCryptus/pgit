import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { createDemoHarness } from "@cognotik/e2e-demo-kit";

export const REPO_ROOT = path.resolve(import.meta.dirname, "..", "..");

export function resolvePgitBinDir(): string {
  const releaseDir = path.join(REPO_ROOT, "target", "release");
  if (existsSync(path.join(releaseDir, "pgit"))) return releaseDir;
  const debugDir = path.join(REPO_ROOT, "target", "debug");
  if (existsSync(path.join(debugDir, "pgit"))) return debugDir;
  throw new Error(
    `pgit binary not found in ${releaseDir} or ${debugDir}. Run \`cargo build\` first.`,
  );
}

export const harness = createDemoHarness({
  projectName: "pgit",
  brandLabel: "pgit · Persistent Git Cache",
  repoRoot: REPO_ROOT,
  repoUrl: "https://github.com/SimiaCryptus/pgit",
  installCmd:
    "curl -fsSL https://raw.githubusercontent.com/SimiaCryptus/pgit/main/install.sh | sh",
  defaultTheme: "dark",
  startServer: async () => ({
    url: "about:blank",
    port: 0,
    stop: async () => {},
  }),
});

export const {
  DEMO_ROOT,
  SERIES_DIR,
  setupEpisode,
  defineEpisode,
  showIntroSplash,
  showOutroSplash,
  buildSeriesIndex,
} = harness;

function gitIn(cwd: string, args: string[]): string {
  return execFileSync("git", ["-C", cwd, ...args], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
    env: {
      ...process.env,
      GIT_AUTHOR_NAME: "Demo Developer",
      GIT_AUTHOR_EMAIL: "dev@example.com",
      GIT_COMMITTER_NAME: "Demo Developer",
      GIT_COMMITTER_EMAIL: "dev@example.com",
      GIT_ALLOW_PROTOCOL: "file",
    },
  }).trim();
}

/** Create a bare local upstream repo with realistic files so pgit clones run offline. */
export function createSampleBareRepo(
  parentDir: string,
  name: string,
  files: Record<string, string>,
): string {
  const bareDir = path.join(parentDir, `${name}.git`);
  const seedDir = path.join(parentDir, `${name}-seed`);
  mkdirSync(bareDir, { recursive: true });
  mkdirSync(seedDir, { recursive: true });

  gitIn(bareDir, ["init", "--bare", "-b", "main"]);
  gitIn(seedDir, ["init", "-b", "main"]);
  for (const [relPath, content] of Object.entries(files)) {
    const abs = path.join(seedDir, relPath);
    mkdirSync(path.dirname(abs), { recursive: true });
    writeFileSync(abs, content, "utf8");
  }
  gitIn(seedDir, ["add", "."]);
  gitIn(seedDir, ["commit", "-m", `Initial ${name} commit`]);
  gitIn(seedDir, ["remote", "add", "origin", bareDir]);
  gitIn(seedDir, ["push", "-u", "origin", "main"]);
  return bareDir;
}

/** Create a superproject bare repo with two branches that have different submodule topologies. */
export function createSubmoduleSuperproject(parentDir: string): {
  superBare: string;
  libABare: string;
  libBBare: string;
} {
  const libABare = createSampleBareRepo(parentDir, "lib-alpha", {
    "README.md": "# lib-alpha\nCore math helpers.\n",
    "src/math.rs": "pub fn add(a: i32, b: i32) -> i32 { a + b }\n",
  });
  const libBBare = createSampleBareRepo(parentDir, "lib-beta", {
    "README.md": "# lib-beta\nFormatting helpers.\n",
    "src/fmt.rs": "pub fn banner(s: &str) -> String { format!(\"== {s} ==\") }\n",
  });

  const superBare = path.join(parentDir, "superproject.git");
  const seedDir = path.join(parentDir, "superproject-seed");
  mkdirSync(superBare, { recursive: true });
  mkdirSync(seedDir, { recursive: true });
  gitIn(superBare, ["init", "--bare", "-b", "main"]);
  gitIn(seedDir, ["init", "-b", "main"]);

  writeFileSync(path.join(seedDir, "README.md"), "# Superproject\n", "utf8");
  gitIn(seedDir, ["add", "README.md"]);
  gitIn(seedDir, ["commit", "-m", "Initial superproject"]);
  gitIn(seedDir, [
    "-c",
    "protocol.file.allow=always",
    "submodule",
    "add",
    libABare,
    "libs/alpha",
  ]);
  gitIn(seedDir, ["commit", "-m", "Add libs/alpha submodule"]);

  // Feature branch replaces/adds libs/beta
  gitIn(seedDir, ["checkout", "-b", "feature-beta"]);
  gitIn(seedDir, [
    "-c",
    "protocol.file.allow=always",
    "submodule",
    "add",
    libBBare,
    "libs/beta",
  ]);
  gitIn(seedDir, ["commit", "-m", "Add libs/beta submodule on feature-beta"]);

  gitIn(seedDir, ["checkout", "main"]);
  gitIn(seedDir, ["remote", "add", "origin", superBare]);
  gitIn(seedDir, ["push", "-u", "origin", "main", "feature-beta"]);
  return { superBare, libABare, libBBare };
}
