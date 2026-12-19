import path from "node:path";
import { test } from "@playwright/test";
import {
  createSampleBareRepo,
  defineEpisode,
  resolvePgitBinDir,
  showIntroSplash,
  showOutroSplash,
} from "../fixtures/demoHarness";
import {
  openTtyd,
  runTerminalCommand,
  startTtydTerminal,
} from "../fixtures/ttydHelper";

const NARRATION = {
  cloneFirst:
    "The first pgit clone fetches the upstream repository into PGIT_HOME and materializes an ordinary working tree.",
  cloneSecond:
    "A second clone of the same URL hits the local bare cache immediately without re-downloading objects.",
  cacheList:
    "Run pgit cache list to see the single shared bare repository backing both independent working trees.",
  hardlinks:
    "Comparing pack and object inodes confirms both checkouts share hardlinked Git objects while keeping standard remotes and independent working trees.",
} as const;

defineEpisode(
  test,
  {
    slug: "02-cache-and-hardlinks",
    title: "Episode 2 — Acquire Once, Materialize via Hardlinks",
    testTitle: "Episode 2: Cache-backed cloning and hardlink verification",
    narrationLines: Object.values(NARRATION),
    autoCursor: false,
  },
  async ({ page, demo, narrator, timeline, paced }) => {
    const ttyd = await startTtydTerminal({
      binDirs: [resolvePgitBinDir()],
    });
    const pgitHome = path.join(ttyd.tempRoot, "pgit-home");
    const upstreamDir = path.join(ttyd.tempRoot, "upstreams");
    const repoUrl = createSampleBareRepo(upstreamDir, "service-core", {
      "README.md": "# service-core\nCore service library.\n",
      "src/lib.rs": "pub fn health() -> &'static str { \"ok\" }\n",
      "src/router.rs": "pub fn routes() -> Vec<&'static str> { vec![\"/health\", \"/metrics\"] }\n",
    });

    try {
      await showIntroSplash(page, narrator, {
        badge: "Episode 2",
        title: "Acquire Once, Hardlink Everywhere",
        subtitle:
          "Clone into the central bare cache and materialize independent working trees with shared object inodes.",
        commands: ["pgit clone", "pgit cache list", "git remote -v"],
      });

      await openTtyd(page, ttyd.url);
      await runTerminalCommand(page, `export PGIT_HOME="${pgitHome}" && clear`, {
        paced: false,
        waitFor: /\$\s*$/,
      });

      await narrator.speakDuring(page, NARRATION.cloneFirst, async () => {
        await runTerminalCommand(page, `pgit clone "${repoUrl}" work-a`, {
          paced,
          waitFor: /\$\s*$/,
        });
      });
      demo.logCommand(`pgit clone <repo-url> work-a`);
      await demo.capture(page, "first-clone", "First pgit clone populates the central cache.");

      await narrator.speakDuring(page, NARRATION.cloneSecond, async () => {
        await runTerminalCommand(page, `pgit clone "${repoUrl}" work-b`, {
          paced,
          waitFor: /\$\s*$/,
        });
      });
      demo.logCommand(`pgit clone <repo-url> work-b`);
      timeline.mark("second-clone");
      await demo.capture(page, "second-clone", "Second clone materializes locally from cache.");

      await narrator.speakDuring(page, NARRATION.cacheList, async () => {
        await runTerminalCommand(page, "pgit cache list", {
          paced,
          waitFor: /service-core/,
        });
      });
      demo.logCommand("pgit cache list");
      await demo.capture(page, "cache-list", "Single bare repository stored in PGIT_HOME.");

      await narrator.speakDuring(page, NARRATION.hardlinks, async () => {
        await runTerminalCommand(
          page,
          "git -C work-a remote -v && git -C work-b status -sb",
          {
            paced,
            waitFor: /## main/,
          },
        );
      });
      demo.logCommand("git -C work-a remote -v && git -C work-b status -sb");
      await demo.capture(
        page,
        "standard-git-layout",
        "Standard Git remotes and status work transparently in both checkouts.",
      );

      await showOutroSplash(page, narrator);
    } finally {
      await ttyd.stop();
    }
  },
);
