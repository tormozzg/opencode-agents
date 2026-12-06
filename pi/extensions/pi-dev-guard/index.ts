/// <reference lib="es2020" />
/**
 * pi-dev-guard — technical enforcement of the pi edition's role write-scopes.
 *
 * Enforces: for pack agents only (identified by the "You are the **<role>**" line in
 * their system prompt), `edit`/`write` targets must fall under the role's allowed
 * scopes relative to the MAIN repo root (resolved from the git common dir, since a
 * child cwd may be a harness-managed worktree).
 *
 * Cannot enforce: bash discipline — shell writes (echo >, tee, sed -i, ...) are
 * instruction-level by design; this guard deliberately handles only `edit` and
 * `write` and never touches read/search/bash tools. Path logic assumes POSIX
 * separators ("/"), matching the platforms the pack installs on.
 *
 * Fail-open by design: unknown agents (not from this pack) are never interfered
 * with, and any internal error allows the call. Disabling the guard is one settings
 * entry: remove pi-dev-guard from the enabled extensions list.
 *
 * Single file, no dependencies: node builtins are lazy-loaded through computed
 * dynamic imports (an unresolvable-by-tsc specifier), and the lib reference above
 * lets a bare `tsc --noEmit <file>` typecheck without @types/node or tsconfig.
 */

/** A known role's write policy. `policyFor` returns null for roles outside this pack. */
export type Policy =
  | { kind: "allowAll" }
  | { kind: "scopes"; scopes: string[] }
  | { kind: "none" };

/** Matches the identity line every pack agent body starts with. */
const ROLE_PATTERN = /^You are the \*\*([a-z0-9-]+)\*\*(?: agent)?\./m;

const POLICIES: Record<string, Policy> = {
  planner: { kind: "scopes", scopes: [".pi-dev/plans/**"] },
  "team-lead": { kind: "scopes", scopes: [".pi-dev/**"] },
  explore: { kind: "scopes", scopes: [".pi-dev/evidence/**", ".pi-dev/tmp/**"] },
  "qa-inspector": { kind: "scopes", scopes: [".pi-dev/evidence/**", ".pi-dev/tmp/**"] },
  "security-reviewer": { kind: "scopes", scopes: [".pi-dev/evidence/**", ".pi-dev/tmp/**"] },
  architect: { kind: "scopes", scopes: [".pi-dev/evidence/**"] },
  // Defense in depth: these roles' tool allowlists already omit edit/write.
  "code-reviewer": { kind: "none" },
  "plan-reviewer": { kind: "none" },
  discuss: { kind: "none" },
  worker: { kind: "allowAll" },
};

/** Extracts the pack role from a system prompt; null for anything else. */
export function resolveRole(systemPrompt: string | null | undefined): string | null {
  if (typeof systemPrompt !== "string") return null;
  const match = ROLE_PATTERN.exec(systemPrompt);
  return match === null ? null : match[1];
}

/** The policy for a role, or null when the role is not from this pack. */
export function policyFor(role: string | null): Policy | null {
  if (role === null) return null;
  const policy = POLICIES[role];
  return policy === undefined ? null : policy;
}

// --- POSIX path helpers (pure; keep the decision layer free of node imports) ---

/** path.resolve semantics for POSIX paths: absolute `p` wins, `.`/`..` collapse. */
function resolvePosix(base: string, p: string): string {
  const abs = p.charAt(0) === "/" ? p : base + "/" + p;
  const out: string[] = [];
  const segments = abs.split("/");
  for (let i = 0; i < segments.length; i++) {
    const segment = segments[i];
    if (segment === "" || segment === ".") continue;
    if (segment === "..") {
      out.pop();
      continue;
    }
    out.push(segment);
  }
  return "/" + out.join("/");
}

/** path.relative semantics for absolute POSIX paths; "" when equal. */
function relativePosix(from: string, to: string): string {
  const fromSegs = from.split("/");
  const toSegs = to.split("/");
  let i = 0;
  while (i < fromSegs.length && i < toSegs.length && fromSegs[i] === toSegs[i]) i++;
  let rel = "";
  for (let j = i; j < fromSegs.length; j++) {
    if (fromSegs[j].length > 0) rel += "../";
  }
  rel += toSegs.slice(i).join("/");
  return rel;
}

function dirnamePosix(p: string): string {
  const norm = resolvePosix("/", p);
  const cut = norm.lastIndexOf("/");
  return cut <= 0 ? "/" : norm.slice(0, cut);
}

/**
 * Hand-rolled glob match (`**` = zero or more path segments, `*` = any run of
 * characters within one segment) so a write target can be checked against a scope
 * pattern without dependencies.
 */
export function globMatch(pattern: string, relPath: string): boolean {
  return matchSegments(pattern.split("/"), relPath.split("/"));
}

function matchSegments(pattern: string[], segments: string[]): boolean {
  if (pattern.length === 0) return segments.length === 0;
  const head = pattern[0];
  const rest = pattern.slice(1);
  if (head === "**") {
    for (let i = 0; i <= segments.length; i++) {
      if (matchSegments(rest, segments.slice(i))) return true;
    }
    return false;
  }
  if (segments.length === 0) return false;
  return matchSegment(head, segments[0]) && matchSegments(rest, segments.slice(1));
}

function matchSegment(pattern: string, value: string): boolean {
  let p = 0;
  let v = 0;
  let star = -1;
  let starV = 0;
  while (v < value.length) {
    if (p < pattern.length && pattern[p] === value[v]) {
      p++;
      v++;
    } else if (p < pattern.length && pattern[p] === "*") {
      star = p;
      starV = v;
      p++;
    } else if (star !== -1) {
      p = star + 1;
      starV++;
      v = starV;
    } else {
      return false;
    }
  }
  while (p < pattern.length && pattern[p] === "*") p++;
  return p === pattern.length;
}

export interface EvaluateArgs {
  toolName: string;
  inputPath: unknown;
  role: string;
  policy: Policy;
  cwd: string;
  mainRoot: string;
}

/**
 * Pure decision: null = allow, non-null = the block reason. No IO; cwd and mainRoot
 * are supplied by the caller. Fails open when the target path cannot be judged.
 */
export function evaluate(args: EvaluateArgs): string | null {
  if (args.toolName !== "edit" && args.toolName !== "write") return null;
  if (args.policy.kind === "allowAll") return null;
  if (typeof args.inputPath !== "string" || args.inputPath.length === 0) return null;
  if (args.policy.kind === "none") return blockReason(args.role, args.policy, args.inputPath);

  const target = resolvePosix(args.cwd, args.inputPath);
  const root = resolvePosix("/", args.mainRoot);
  const rel = relativePosix(root, target);
  // Outside the main repo root no scope pattern can cover the target
  // (relativePosix output is either clean or starts with "../").
  if (rel === "" || rel.indexOf("../") === 0) {
    return blockReason(args.role, args.policy, args.inputPath);
  }
  const allowed = args.policy.scopes.some((scope) => globMatch(scope, rel));
  return allowed ? null : blockReason(args.role, args.policy, args.inputPath);
}

function blockReason(role: string, policy: Policy & { kind: "none" | "scopes" }, inputPath: string): string {
  if (policy.kind === "none") {
    return "pi-dev-guard: " + role + " may not edit or write any files (target: " + inputPath + ")";
  }
  return (
    "pi-dev-guard: " + role + " may write only under " + policy.scopes.join(", ") +
    " (target: " + inputPath + ")"
  );
}

// --- IO layer: node builtins loaded lazily so the file stays single and dependency-free ---

let ioModules: any = null; // { execFileSync, existsSync, cwd }

async function ensureIoModules(): Promise<any> {
  if (ioModules === null) {
    const childProcess: any = await import("node:" + "child_process");
    const fsModule: any = await import("node:" + "fs");
    const processModule: any = await import("node:" + "process");
    const cwd = processModule.cwd !== undefined ? processModule.cwd : processModule.default.cwd;
    ioModules = {
      execFileSync: childProcess.execFileSync,
      existsSync: fsModule.existsSync,
      cwd: cwd,
    };
  }
  return ioModules;
}

/** Real git lookup: raw `git rev-parse --git-common-dir` output for cwd, or null. */
export async function gitCommonDir(cwd: string): Promise<string | null> {
  const io = await ensureIoModules();
  try {
    const out: unknown = io.execFileSync(
      "git",
      ["rev-parse", "--path-format=absolute", "--git-common-dir"],
      { cwd: cwd, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] },
    );
    if (typeof out !== "string") return null;
    const dir = out.trim();
    return dir.length > 0 ? dir : null;
  } catch {
    return null;
  }
}

/**
 * Main repo root from the git common dir's parent (<root>/.git -> <root>), falling
 * back to cwd when git fails or is absent. The git lookup is injectable so tests
 * can stub it; the real implementation is the async gitCommonDir above.
 */
export function resolveMainRoot(gitFn: (cwd: string) => string | null, cwd: string): string {
  const commonDir = gitFn(cwd);
  if (typeof commonDir === "string" && commonDir.length > 0) {
    return dirnamePosix(resolvePosix("/", commonDir));
  }
  return resolvePosix("/", cwd);
}

/**
 * Wires the guard into pi. Per session it resolves the role once from the system
 * prompt options (failure there means unknown role, i.e. no enforcement) and caches
 * the main repo root, re-resolving only when the cached root disappears.
 */
export default function (pi: any): void {
  // undefined = not resolved yet this session; null = role unknown -> no enforcement.
  let cached: { role: string; policy: Policy } | null | undefined;
  let sessionCwd: string | null = null;
  let cachedMainRoot: string | null = null;

  pi.on("tool_call", async (event: any, ctx: any) => {
    try {
      const toolName: unknown = event?.toolName;
      if (toolName !== "edit" && toolName !== "write") return undefined;

      if (cached === undefined) {
        let prompt: unknown;
        try {
          const options = ctx?.getSystemPromptOptions?.();
          prompt = options?.forceSystemPrompt ?? options?.customPrompt;
          if (typeof options?.cwd === "string") sessionCwd = options.cwd;
        } catch {
          prompt = undefined; // missing/broken prompt options: treat as unknown role
        }
        const role = resolveRole(typeof prompt === "string" ? prompt : undefined);
        const policy = policyFor(role);
        cached = policy === null || role === null ? null : { role: role, policy: policy };
      }
      if (cached === null) return undefined; // not one of ours

      const io = await ensureIoModules();
      const cwd = sessionCwd === null ? io.cwd() : sessionCwd;
      if (cachedMainRoot === null || !io.existsSync(cachedMainRoot)) {
        const commonDir = await gitCommonDir(cwd);
        // The sync gitFn seam exists for tests; the real dir is already fetched.
        cachedMainRoot = resolveMainRoot(() => commonDir, cwd);
      }
      const reason = evaluate({
        toolName: toolName,
        inputPath: event?.input?.path,
        role: cached.role,
        policy: cached.policy,
        cwd: cwd,
        mainRoot: cachedMainRoot,
      });
      return reason === null ? undefined : { block: true, reason: reason };
    } catch {
      return undefined; // the guard must never break a session
    }
  });
}
