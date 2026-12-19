import path from "node:path";
import { test } from "@playwright/test";
import {
  createSubmoduleSuperproject,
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
  cloneSub:
    "Clone a superproject recursively with pgit. Both the superproject and its submodules are acquired into the central cache.",
  switchBranch:
    "Switch to feature-beta. pgit automatically reconciles branch-local submodules from the cache so libs/beta appears immediately.",
  cacheHygiene:
    "Run pgit cache gc --all and pgit cache status to keep the central bare store compact and inspect total cached repositories.",
} as const;

defineEpisode(
  test,
  {
    slug: "03-branch-local-submodules",
    title: "Episode 3 — Branch-Local Submodules & Cache Hygiene",
    testTitle: "Episode 3: Recursive submodule cloning, branch switching, and cache gc",
    narrationLines: Object.values(NARRATION),
    autoCursor: false,
  },
  async ({ page, demo, narrator, timeline, paced }) => {
    const ttyd = await startTtydTerminal({
      binDirs: [resolvePgitBinDir()],
      env: {
        GIT_ALLOW_PROTOCOL: "file",
      },
    });
    const pgitHome = path.join(ttyd.tempRoot, "pgit-home");
    const upstreamDir = path.join(ttyd.tempRoot, "upstreams");
    const { superBare } = createSubmoduleSuperproject(upstreamDir);

    try {
      await showIntroSplash(page, narrator, {
        badge: "Episode 3",
        title: "Branch-Local Submodules & GC",
        subtitle:
          "Auto-reconcile submodules on branch switch and maintain the central cache safely.",
        commands: ["pgit clone --recurse-submodules", "pgit switch", "pgit cache gc --all"],
      });

      await openTtyd(page, ttyd.url);
      await runTerminalCommand(
        page,
        `export PGIT_HOME="${pgitHome}" && git config --global protocol.file.allow always && clear`,
        {
          paced: false,
          waitFor: /\$\s*$/,
        },
      );

      await narrator.speakDuring(page, NARRATION.cloneSub, async () => {
        await runTerminalCommand(
          page,
          `pgit clone --recurse-submodules "${superBare}" app && cd app && ls libs/`,
          {
            paced,
            waitFor: /alpha/,
          },
        );
      });
      demo.logCommand("pgit clone --recurse-submodules <superproject> app && ls app/libs/");
      await demo.capture(page, "submodule-clone", "Superproject cloned with libs/alpha initialized.");

      await narrator.speakDuring(page, NARRATION.switchBranch, async () => {
        await runTerminalCommand(page, "pgit switch feature-beta && ls libs/", {
          paced,
          waitFor: /beta/,
        });
      });
      demo.logCommand("pgit switch feature-beta && ls libs/");
      timeline.mark("branch-switched");
      await demo.capture(
        page,
        "branch-switch-submodules",
        "pgit switch reconciles branch-local submodules automatically.",
      );

      await narrator.speakDuring(page, NARRATION.cacheHygiene, async () => {
        await runTerminalCommand(page, "pgit cache gc --all && pgit cache status", {
          paced,
          waitFor: /Repositories:\s*[1-9]/,
        });
      });
      demo.logCommand("pgit cache gc --all && pgit cache status");
      await demo.capture(
        page,
        "cache-gc-status",
        "Safe lock-protected garbage collection and cache summary.",
      );

      await showOutroSplash(page, narrator);
    } finally {
      await ttyd.stop();
    }
  },
);
