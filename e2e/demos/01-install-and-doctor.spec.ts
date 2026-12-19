import { test } from "@playwright/test";
import {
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
  intro:
    "pgit wraps standard Git with a central bare-repository cache so you acquire remotes once and materialize working trees via zero-copy hardlinks.",
  install:
    "After installing pgit onto your PATH, verify it is available and check the underlying Git version.",
  doctor:
    "Run pgit doctor to verify Git compatibility, your PGIT_HOME cache root, and same-filesystem hardlink support.",
  status:
    "Check pgit cache status to inspect repository count, disk usage, and hardlink readiness before your first clone.",
} as const;

defineEpisode(
  test,
  {
    slug: "01-install-and-doctor",
    title: "Episode 1 — Install, Setup & Diagnostics",
    testTitle: "Episode 1: Verify pgit installation and run diagnostics",
    narrationLines: Object.values(NARRATION),
    autoCursor: false,
  },
  async ({ page, demo, narrator, timeline, paced }) => {
    const ttyd = await startTtydTerminal({
      binDirs: [resolvePgitBinDir()],
    });
    const pgitHome = `${ttyd.homeDir}/.pgit`;

    try {
      await showIntroSplash(page, narrator, {
        badge: "Episode 1",
        title: "Install, Setup & Diagnostics",
        subtitle:
          "Verify pgit on PATH, inspect PGIT_HOME, and confirm same-volume hardlink support.",
        commands: ["which pgit", "pgit doctor", "pgit cache status"],
      });

      await openTtyd(page, ttyd.url);
      await narrator.say(page, NARRATION.intro);

      await narrator.speakDuring(page, NARRATION.install, async () => {
        await runTerminalCommand(
          page,
          `export PGIT_HOME="${pgitHome}" && which pgit && pgit --version`,
          {
            paced,
            waitFor: /git version/,
          },
        );
      });
      demo.logCommand("which pgit && pgit --version");
      await demo.capture(page, "pgit-version", "Verifying pgit on PATH and Git version.");

      await narrator.speakDuring(page, NARRATION.doctor, async () => {
        await runTerminalCommand(page, "pgit doctor", {
          paced,
          waitFor: /Hardlink FS:/,
        });
      });
      demo.logCommand("pgit doctor");
      timeline.mark("pgit-doctor");
      await demo.capture(
        page,
        "pgit-doctor",
        "pgit doctor confirms same-filesystem hardlink readiness.",
      );

      await narrator.speakDuring(page, NARRATION.status, async () => {
        await runTerminalCommand(page, "pgit cache status", {
          paced,
          waitFor: /Repositories:\s*0/,
        });
      });
      demo.logCommand("pgit cache status");
      await demo.capture(
        page,
        "pgit-cache-status",
        "Initial cache status showing an empty PGIT_HOME ready for clones.",
      );

      await showOutroSplash(page, narrator);
    } finally {
      await ttyd.stop();
    }
  },
);
