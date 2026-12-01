import { expect, test } from "bun:test";
import { renderNotes } from "../../scripts/release-notes";

const REPO = "owner/repo";

test("groups conventional commits, strips the type, links issues, skips build commits", () => {
  const notes = renderNotes([
    { subject: "feat(cli): add --dry-run", body: "" },
    { subject: "fix: retry yt-dlp downloads on transient HTTP 403", body: "YouTube...\n\nFixes #1" },
    { subject: "fix: two issues at once", body: "Fixes #2\nCloses #3" },
    { subject: "docs: add banner", body: "" },
    { subject: "build: rebuild bundle", body: "" },
    { subject: "Merge branch 'x'", body: "" },
    { subject: "plain subject without type", body: "" },
  ], "v0.1.0", "v0.1.1", REPO);
  expect(notes).toBe(
    "## Features\n\n- Add --dry-run\n\n" +
    "## Fixes\n\n- Retry yt-dlp downloads on transient HTTP 403 (#1)\n- Two issues at once (#2, #3)\n\n" +
    "## Other\n\n- Add banner\n- Plain subject without type\n\n" +
    "**Full Changelog**: https://github.com/owner/repo/compare/v0.1.0...v0.1.1\n",
  );
});

test("first release (no previous tag) has no commit list", () => {
  expect(renderNotes([{ subject: "example v0.1.0", body: "" }], null, "v0.1.0", REPO)).toBe(
    "Initial release.\n\n**Full Changelog**: https://github.com/owner/repo/commits/v0.1.0\n",
  );
});

test("empty sections are omitted; nothing but build commits still gives the changelog link", () => {
  expect(renderNotes([{ subject: "build: rebuild bundle", body: "" }], "v1", "v2", REPO)).toBe(
    "**Full Changelog**: https://github.com/owner/repo/compare/v1...v2\n",
  );
});

test("breaking commits come first, under Before you update", () => {
  const notes = renderNotes([
    { subject: "feat: a", body: "" },
    { subject: "feat!: everything inside is called lacet", body: "" },
    { subject: "fix(x)!: y", body: "Fixes #4" },
    { subject: "feat: z", body: "More.\n\nBREAKING CHANGE: w" },
  ], "v1", "v2", REPO);
  expect(notes).toBe(
    "## Before you update\n\n- Everything inside is called lacet\n- Y (#4)\n- Z\n\n" +
    "## Features\n\n- A\n\n" +
    "**Full Changelog**: https://github.com/owner/repo/compare/v1...v2\n",
  );
});

test("a breaking commit is shown even when its type is skipped", () => {
  const notes = renderNotes([
    { subject: "build!: the bundle needs bun 2", body: "" },
    { subject: "build: rebuild bundle", body: "BREAKING CHANGE: old bundles stop working" },
    { subject: "build: rebuild bundle again", body: "" },
  ], "v1", "v2", REPO);
  expect(notes).toBe(
    "## Before you update\n\n- The bundle needs bun 2\n- Rebuild bundle\n\n" +
    "**Full Changelog**: https://github.com/owner/repo/compare/v1...v2\n",
  );
});
