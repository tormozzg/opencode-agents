// Tests for pi/extensions/pi-dev-guard/index.ts — runs under plain node (node 24
// strips TS types on import). The git lookup is exercised through the injectable
// `resolveMainRoot(gitFn, cwd)` seam; the real-git case uses a throwaway repo in
// the OS temp dir, touching nothing in either checkout.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  evaluate,
  globMatch,
  gitCommonDir,
  policyFor,
  resolveMainRoot,
  resolveRole,
} from "../extensions/pi-dev-guard/index.ts";

const failures = [];
let passed = 0;
const checks = [];

function check(name, fn) {
  checks.push([name, fn]);
}

function report(name, err) {
  if (err === undefined) {
    passed++;
    console.log("ok   - " + name);
  } else {
    failures.push({ name, err });
    console.log("FAIL - " + name);
    console.log("       " + (err && err.message ? err.message.split("\n")[0] : err));
  }
}

const MAIN = "/repo/main";
const WT = "/repo/main/.worktrees/wt";

// --- role detection: the exact identity lines used by pi/agents/*.md bodies ---
const ROLE_LINES = {
  planner: "You are the **planner** agent. You produce ONE decision-complete work plan.",
  "team-lead": "You are the **team-lead** agent. You are a **conductor, not a musician**.",
  worker: "You are the **worker** agent. You implement the task you were given.",
  discuss: "You are the **discuss** agent. You are a **thinking partner, not an implementer**.",
  architect: "You are the **architect** agent. You design the architecture for complex work.",
  explore: "You are the **explore** agent. You investigate topics and return evidence-backed findings.",
  "plan-reviewer": "You are the **plan-reviewer**. You review work plans and return a verdict.",
  "code-reviewer": "You are the **code-reviewer**. You review completed work.",
  "qa-inspector": "You are the **qa-inspector**. You execute the plan's QA scenarios.",
  "security-reviewer": "You are the **security-reviewer**. You perform independent, read-only security reviews.",
};

check("resolveRole matches every pack agent's identity line", () => {
  for (const [role, line] of Object.entries(ROLE_LINES)) {
    assert.equal(resolveRole(line), role, "expected " + role + " from: " + line);
  }
});

check("resolveRole returns null for foreign or missing prompts", () => {
  assert.equal(resolveRole("You are a helpful assistant running inside a harness."), null);
  assert.equal(resolveRole("Reviewing a diff. You are the **code-reviewer** mentioned mid-text."), null);
  assert.equal(resolveRole(undefined), null);
  assert.equal(resolveRole(null), null);
  assert.equal(resolveRole(""), null);
});

// --- policies ---
check("policyFor maps roles to scope/none/allowAll and null for unknown", () => {
  assert.equal(policyFor(null), null);
  assert.equal(policyFor("not-a-pack-agent"), null);
  assert.deepEqual(policyFor("worker"), { kind: "allowAll" });
  assert.deepEqual(policyFor("planner"), { kind: "scopes", scopes: [".pi-dev/plans/**"] });
  assert.deepEqual(policyFor("team-lead"), { kind: "scopes", scopes: [".pi-dev/**"] });
  assert.deepEqual(policyFor("architect"), { kind: "scopes", scopes: [".pi-dev/evidence/**"] });
  assert.deepEqual(policyFor("explore"), { kind: "scopes", scopes: [".pi-dev/evidence/**", ".pi-dev/tmp/**"] });
  assert.deepEqual(policyFor("qa-inspector"), { kind: "scopes", scopes: [".pi-dev/evidence/**", ".pi-dev/tmp/**"] });
  assert.deepEqual(policyFor("security-reviewer"), { kind: "scopes", scopes: [".pi-dev/evidence/**", ".pi-dev/tmp/**"] });
  assert.deepEqual(policyFor("code-reviewer"), { kind: "none" });
  assert.deepEqual(policyFor("plan-reviewer"), { kind: "none" });
  assert.deepEqual(policyFor("discuss"), { kind: "none" });
});

// --- glob semantics ---
check("globMatch implements ** (zero or more segments) and * (within one segment)", () => {
  assert.equal(globMatch(".pi-dev/plans/**", ".pi-dev/plans/x.md"), true);
  assert.equal(globMatch(".pi-dev/plans/**", ".pi-dev/plans"), true); // ** may match zero segments
  assert.equal(globMatch(".pi-dev/plans/**", ".pi-dev/plans/drafts/y.md"), true);
  assert.equal(globMatch(".pi-dev/plans/**", ".pi-dev/plans-seg/x.md"), false);
  assert.equal(globMatch(".pi-dev/plans/**", ".pi-dev/evidence/x.md"), false);
  assert.equal(globMatch(".pi-dev/**", ".pi-dev/notepads/p/todo.md"), true);
  assert.equal(globMatch(".pi-dev/**", ".pi-dev"), true);
  assert.equal(globMatch(".pi-dev/**", ".pi-dev-evil/x"), false);
  assert.equal(globMatch("src/*.ts", "src/a.ts"), true);
  assert.equal(globMatch("src/*.ts", "src/deep/a.ts"), false);
  assert.equal(globMatch("**", "a/b/c.ts"), true);
});

function evalCase(role, inputPath, opts = {}) {
  const policy = policyFor(role);
  if (policy === null) return null; // unknown role: no enforcement before evaluate
  return evaluate({
    toolName: opts.toolName ?? "write",
    inputPath,
    role,
    policy,
    cwd: opts.cwd ?? MAIN,
    mainRoot: opts.mainRoot ?? MAIN,
  });
}

// --- planner ---
check("planner blocked on README.md", () => {
  const reason = evalCase("planner", "README.md");
  assert.ok(reason !== null, "expected a block");
  assert.match(reason, /^pi-dev-guard: planner may write only under \.pi-dev\/plans\/\*\* \(target: README\.md\)$/);
});

check("planner allowed on absolute <mainRoot>/.pi-dev/plans/x.md", () => {
  assert.equal(evalCase("planner", MAIN + "/.pi-dev/plans/x.md"), null);
});

check("planner allowed on relative .pi-dev/plans/x.md (and drafts)", () => {
  assert.equal(evalCase("planner", ".pi-dev/plans/x.md"), null);
  assert.equal(evalCase("planner", ".pi-dev/plans/drafts/x.md"), null);
});

check("planner blocked outside .pi-dev/plans, incl. escaping the repo root", () => {
  assert.ok(evalCase("planner", ".pi-dev/evidence/x.md") !== null);
  assert.ok(evalCase("planner", MAIN + "/src/a.ts") !== null);
  assert.ok(evalCase("planner", "../outside/a.md") !== null);
});

// --- team-lead ---
check("team-lead allowed under .pi-dev/** (e.g. notepads), blocked in src", () => {
  assert.equal(evalCase("team-lead", ".pi-dev/notepads/p/todo.md"), null);
  assert.equal(evalCase("team-lead", MAIN + "/.pi-dev/tmp/run-artifact.txt"), null);
  assert.match(evalCase("team-lead", "src/a.ts"), /^pi-dev-guard: team-lead may write only under \.pi-dev\/\*\*/);
});

// --- evidence/tmp trio ---
check("explore, qa-inspector, security-reviewer confined to evidence + tmp", () => {
  for (const role of ["explore", "qa-inspector", "security-reviewer"]) {
    assert.equal(evalCase(role, ".pi-dev/evidence/plan/evidence.md"), null, role + " evidence");
    assert.equal(evalCase(role, ".pi-dev/tmp/run.txt"), null, role + " tmp");
    assert.ok(evalCase(role, "src/a.ts") !== null, role + " src blocked");
    assert.ok(evalCase(role, ".pi-dev/plans/x.md") !== null, role + " plans blocked");
  }
});

check("architect confined to evidence only", () => {
  assert.equal(evalCase("architect", ".pi-dev/evidence/plan/architecture.md"), null);
  assert.ok(evalCase("architect", ".pi-dev/tmp/run.txt") !== null);
  assert.ok(evalCase("architect", "README.md") !== null);
});

// --- fully blocked roles (defense in depth) ---
check("code-reviewer, plan-reviewer, discuss blocked on every edit/write", () => {
  for (const role of ["code-reviewer", "plan-reviewer", "discuss"]) {
    for (const target of ["README.md", "src/a.ts", ".pi-dev/evidence/x.md", MAIN + "/.pi-dev/plans/x.md"]) {
      assert.match(evalCase(role, target), new RegExp("^pi-dev-guard: " + role), role + " -> " + target);
      assert.match(evalCase(role, target, { toolName: "edit" }), /^pi-dev-guard: /, role + " edit " + target);
    }
  }
});

// --- worker ---
check("worker allowed everywhere for edit and write", () => {
  assert.equal(evalCase("worker", "src/a.ts"), null);
  assert.equal(evalCase("worker", MAIN + "/anything/goes.md", { toolName: "edit" }), null);
  assert.equal(evalCase("worker", "README.md"), null);
});

// --- unknown role: no enforcement ---
check("unknown role -> no policy, so no enforcement at all", () => {
  assert.equal(policyFor(resolveRole("You are a helpful assistant.")), null);
  assert.equal(policyFor("someone-elses-agent"), null);
});

// --- tool names other than edit/write are never judged ---
check("bash/read/grep are never blocked by the guard", () => {
  for (const tool of ["bash", "read", "grep", "find", "ls"]) {
    assert.equal(evalCase("code-reviewer", "README.md", { toolName: tool }), null, tool);
    assert.equal(evalCase("planner", "README.md", { toolName: tool }), null, tool);
  }
});

check("missing/blank input path fails open", () => {
  assert.equal(evalCase("planner", undefined), null);
  assert.equal(evalCase("planner", ""), null);
  assert.equal(evalCase("code-reviewer", undefined), null);
});

// --- main-root resolution via the injectable git seam (worktree cwd case) ---
check("worktree cwd resolves the main root via the git common dir (mocked git)", () => {
  // In a worktree, `--git-common-dir` answers with the MAIN repo's .git
  // (<main>/.git), not the per-worktree dir; dirname then yields the main root.
  const root = resolveMainRoot(() => MAIN + "/.git", WT);
  assert.equal(root, MAIN);
  // planner naming the MAIN root's plan path absolutely is allowed even though
  // cwd is the worktree — that is what main-root resolution exists for.
  assert.equal(
    evaluate({
      toolName: "write",
      inputPath: MAIN + "/.pi-dev/plans/x.md",
      role: "planner",
      policy: policyFor("planner"),
      cwd: WT,
      mainRoot: root,
    }),
    null,
  );
  // ...while a relative .pi-dev path (landing inside the worktree) and the
  // worktree's own src tree are out of scope.
  assert.ok(
    evaluate({
      toolName: "write",
      inputPath: ".pi-dev/plans/x.md",
      role: "planner",
      policy: policyFor("planner"),
      cwd: WT,
      mainRoot: root,
    }) !== null,
  );
  assert.ok(
    evaluate({
      toolName: "write",
      inputPath: "src/a.ts",
      role: "planner",
      policy: policyFor("planner"),
      cwd: WT,
      mainRoot: root,
    }) !== null,
  );
});

check("resolveMainRoot falls back to cwd when git fails or is absent", () => {
  assert.equal(resolveMainRoot(() => null, MAIN), MAIN);
  assert.equal(resolveMainRoot(() => "", WT), WT);
});

// --- real git: the actual CLI path, in a throwaway repo under the OS temp dir ---
const hasGit = (() => {
  try {
    execFileSync("git", ["--version"], { stdio: ["ignore", "pipe", "ignore"] });
    return true;
  } catch {
    return false;
  }
})();

check("real git worktree: common-dir parent is the main root (integration)", async () => {
  if (!hasGit) {
    console.log("       skipped: git not available");
    return;
  }
  const base = mkdtempSync(path.join(tmpdir(), "pi-dev-guard-test-"));
  try {
    // git reports the resolved (real) path, so expectations use realpath too.
    const main = path.join(realpathSync(base), "main");
    const wt = path.join(realpathSync(base), "wt");
    const git = (args, cwd) => execFileSync("git", args, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
    execFileSync("git", ["init", "-b", "main", main], { stdio: ["ignore", "pipe", "ignore"] });
    git(["-c", "user.email=t@t", "-c", "user.name=t", "commit", "--allow-empty", "-m", "init"], main);
    git(["worktree", "add", wt, "-b", "wt"], main);
    assert.equal(await gitCommonDir(wt), path.join(main, ".git"));
    assert.equal(resolveMainRoot(() => null, wt), path.resolve(wt)); // git failed -> cwd fallback
  } finally {
    rmSync(base, { recursive: true, force: true });
  }
});

for (const [name, fn] of checks) {
  try {
    await fn();
    report(name, undefined);
  } catch (err) {
    report(name, err);
  }
}

console.log("");
if (failures.length > 0) {
  console.log(failures.length + " FAILED, " + passed + " passed");
  process.exitCode = 1;
} else {
  console.log("ALL PASS (" + passed + " checks)");
}
