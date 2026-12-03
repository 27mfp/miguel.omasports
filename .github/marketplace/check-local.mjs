#!/usr/bin/env node
// Local pre-commit/pre-push replica of the Omarchy plugin marketplace checks:
// 1) Manifest & package structure rules (matching scripts/build-catalog.mjs)
// 2) Official automated security baseline (scripts/security-baseline-scanner.mjs)
//    executed directly against the uncommitted local working tree.
//
// Usage:
//   npm run test:marketplace
//   node .github/marketplace/check-local.mjs [--marketplace=/path/to/checkout]
import { execFileSync } from "node:child_process";
import { existsSync, lstatSync, readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const SUPPORTED_KINDS = new Set(["bar", "bar-widget", "menu", "overlay", "panel", "service"]);
const SUPPORTED_BAR_SECTIONS = new Set(["left", "centerBegin", "center", "centerEnd", "tray", "right"]);
const SKIP_DIRS = new Set([".git", "node_modules", ".mypy_cache", ".ruff_cache", "__pycache__", "test-artifacts"]);

function argValue(name) {
  const prefix = `--${name}=`;
  return process.argv.find((a) => a.startsWith(prefix))?.slice(prefix.length) || "";
}

function ensureMarketplaceCheckout() {
  const explicit = argValue("marketplace");
  if (explicit) return resolve(explicit);
  const cached = "/tmp/omarchy-marketplace-check";
  if (!existsSync(join(cached, "scripts", "security-baseline-scanner.mjs"))) {
    console.log("Cloning omacom/omarchy-plugin-marketplace rules into", cached, "...");
    execFileSync("git", [
      "clone", "--depth", "1", "--filter=blob:none", "--sparse",
      "https://github.com/omacom/omarchy-plugin-marketplace.git", cached,
    ], { stdio: "inherit" });
    execFileSync("git", ["-C", cached, "sparse-checkout", "set", "scripts"], { stdio: "inherit" });
  }
  return cached;
}

function validateManifestLocally(root) {
  const manifest = JSON.parse(readFileSync(join(root, "manifest.json"), "utf8"));
  if (manifest.schemaVersion !== 1) throw new Error("manifest.schemaVersion must be 1");
  for (const field of ["id", "name", "version", "author", "description"]) {
    if (typeof manifest[field] !== "string" || !manifest[field].trim()) {
      throw new Error(`manifest.${field} is required`);
    }
  }
  if (manifest.id !== manifest.id.toLowerCase()) throw new Error("community manifest id must be lowercase");
  if (manifest.id.startsWith("omarchy.")) throw new Error("omarchy.* namespace is reserved");
  if (!Array.isArray(manifest.kinds) || manifest.kinds.length === 0 || manifest.kinds.some((k) => !SUPPORTED_KINDS.has(k))) {
    throw new Error("manifest.kinds contains unsupported values");
  }
  if (!manifest.entryPoints || typeof manifest.entryPoints !== "object" || Array.isArray(manifest.entryPoints)) {
    throw new Error("manifest.entryPoints must be an object");
  }
  if (manifest.barWidget?.defaultSection && !SUPPORTED_BAR_SECTIONS.has(manifest.barWidget.defaultSection)) {
    throw new Error(`invalid barWidget.defaultSection: ${manifest.barWidget.defaultSection}`);
  }
  for (const kind of manifest.kinds) {
    const key = kind === "bar-widget" ? "barWidget" : kind;
    const ep = manifest.entryPoints[key];
    if (typeof ep !== "string" || !ep.trim() || ep.startsWith("/") || ep.includes("..") || /[\\:\r\n\0]/.test(ep)) {
      throw new Error(`invalid entryPoint for kind "${kind}": ${ep}`);
    }
    const full = join(root, ep);
    if (!existsSync(full) || lstatSync(full).isSymbolicLink()) {
      throw new Error(`declared entryPoint missing or symlink: ${ep}`);
    }
  }
  for (const doc of ["README.md", "LICENSE"]) {
    if (!existsSync(join(root, doc))) throw new Error(`missing required repo doc: ${doc}`);
  }
  return manifest;
}

async function main() {
  const root = process.cwd();
  const manifest = validateManifestLocally(root);
  const marketplace = ensureMarketplaceCheckout();
  const { buildSecurityBaseline, isSecurityScanPath } = await import(
    pathToFileURL(join(marketplace, "scripts", "security-baseline-scanner.mjs")).href
  );
  const { buildSecurityBaselineReport } = await import(
    pathToFileURL(join(marketplace, "scripts", "security-baseline-report.mjs")).href
  );
  const { verifiedPublicationDisposition } = await import(
    pathToFileURL(join(marketplace, "scripts", "security-baseline-policy.mjs")).href
  );

  const files = [];
  function walk(dir, prefix) {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (SKIP_DIRS.has(entry.name)) continue;
      const full = join(dir, entry.name);
      if (lstatSync(full).isSymbolicLink()) {
        throw new Error(`symlinks are not allowed in plugin repo: ${rel}`);
      }
      if (entry.isDirectory()) {
        walk(full, rel);
      } else if (isSecurityScanPath(rel)) {
        const content = readFileSync(full, "utf8");
        files.push({ path: rel, content, bytes: Buffer.byteLength(content, "utf8") });
      }
    }
  }
  walk(root, "");

  const raw = buildSecurityBaseline({
    repository: "27mfp/miguel.omasports",
    repoUrl: "https://github.com/27mfp/miguel.omasports",
    commitSha: "a".repeat(40),
    files,
  }, {
    requiredPaths: Object.values(manifest.entryPoints),
    listedPlugins: [{ pluginId: manifest.id, manifestPathHint: "manifest.json" }],
  });
  const result = { ...raw, pluginIds: [manifest.id] };

  const allowedPath = join(root, ".github", "marketplace", "allowed-capabilities.json");
  const allowed = existsSync(allowedPath) ? JSON.parse(readFileSync(allowedPath, "utf8")) : [];
  const findings = (result.findings || []).map((f) => `${f.ruleId} @ ${f.path}:${f.line}`);
  const capabilities = (result.capabilities || []).map((c) => c.id || c.capabilityId || String(c));
  const unexpected = capabilities.filter((c) => !allowed.includes(c));
  const disposition = verifiedPublicationDisposition(result);

  console.log(buildSecurityBaselineReport(result, { context: "update" }));
  console.log(`Local marketplace check: ${files.length} files scanned | outcome=${result.outcome} | disposition=${disposition} | findings=${findings.length} | capabilities=${capabilities.length}`);

  if (findings.length > 0 || unexpected.length > 0 || result.blocksApproval) {
    if (findings.length) console.error("Findings:", findings);
    if (unexpected.length) console.error("Unexpected capabilities:", unexpected);
    process.exitCode = 1;
  }
}

main().catch((err) => {
  console.error("Local marketplace check failed:", err.message || err);
  process.exitCode = 1;
});
